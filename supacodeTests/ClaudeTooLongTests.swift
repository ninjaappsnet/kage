import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A file change that gets no card because of its size: Kage says so to an app that asks, and the prompt stays on the
/// Mac. Every other reason is told as it was before.
@MainActor
@Suite(.serialized)
struct ClaudeTooLongTests {
  private typealias Samples = ClaudeQuestionSamples

  nonisolated private static let mostBytes = 65_536
  nonisolated private static let today =
    #"{"requests":[],"waiting":{"kind":"permission","words":"approve Write: a.txt"}}"#
  nonisolated private static let tooLong =
    #"{"requests":[],"waiting":{"kind":"permission","reason":"changeTooLong","words":"approve Write: a.txt"}}"#
  private static let asksForReasons = ["commands": "1", "changes": "1", "reasons": "1"]

  private static func write(_ content: String, to path: String) throws -> Data {
    try JSONSerialization.data(
      withJSONObject: ClaudeChangeProject.message("Write", ["file_path": path, "content": content]))
  }

  /// What goes over Kage's socket for a message, measured apart from the hook.
  private static func length(_ message: Data) throws -> Int {
    let query = [
      "query": "claude-request", "surfaceID": Samples.tab.uuidString, "id": UUID().uuidString, "tool": "Write",
      "message": try #require(String(bytes: message, encoding: .utf8)),
    ]
    return try JSONSerialization.data(withJSONObject: query).count
  }

  private static func message(of bytes: Int, to path: String) throws -> Data {
    let rest = try length(try write("", to: path))
    let message = try write(String(repeating: "x", count: bytes - rest), to: path)
    try #require(try length(message) == bytes)
    return message
  }

  private static func bench(_ sample: ClaudeChangeSample) throws -> ClaudeHookBench {
    let bench = try ClaudeHookBench(isOn: false, allowsChanges: { true })
    bench.sample = sample
    return bench
  }

  private static func list(
    _ bench: ClaudeHookBench, _ params: [String: String] = asksForReasons
  ) async throws -> String {
    let headStart = ClaudeWaits.headStartOfTheHook
    bench.now.withValue { $0 += headStart }
    let list = try await ClaudeChangeSwitchTests.listJSON(params, bench.requests, bench.waits)
    let json = try JSONSerialization.jsonObject(with: list)
    let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
    return try #require(String(bytes: data, encoding: .utf8))
  }

  /// Runs the real hook against Kage's real server, again as long as Kage, which shares this process with every other
  /// test, was too slow to answer the hook's first question: a hook that got no answer shows nothing.
  private static func runHook(
    _ message: Data, _ bench: ClaudeHookBench, words: String = "approve Write: a.txt", since: Any? = Date.now
  ) async throws {
    repeat {
      bench.queries.setValue([])
      try bench.claudeAsksToWrite(words, since: since)
      let hook = try bench.startHook(message)
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
      #expect(!bench.kageWasStarted)
      try #require(await TestKageSocket.hasHeardAll(at: bench.folder.socketOfThisProcess))
    } while bench.queries.value.allSatisfy { $0["query"] == ClaudeRequestQuery.owner.rawValue }
  }

  @Test(.timeLimit(.minutes(1))) func kagesSocketTakesExactlyTheBytesTheHookCounts() async throws {
    #expect(ClaudeRequestQuery.mostBytes == Self.mostBytes)
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let owner = ClaudeRequestQuery.owner.rawValue
    let empty = ["surfaceID": Samples.tab.uuidString, "text": ""]
    let rest = try JSONSerialization.data(withJSONObject: empty.merging(["query": owner]) { $1 }).count
    func reply(to bytes: Int) async throws -> Data {
      let params = empty.merging(["text": String(repeating: "x", count: bytes - rest)]) { $1 }
      return try #require(await TestKageSocket.reply(owner, at: bench.folder.socketOfThisProcess, params))
    }
    #expect(try await reply(to: Self.mostBytes + 1).isEmpty, "Kage answered a query over the limit")
    #expect(try await !reply(to: Self.mostBytes).isEmpty, "Kage dropped a query of exactly the limit")
    #expect(bench.queries.value.map { $0["text"]?.count } == [Self.mostBytes - rest])
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["new.txt", ".env", "id_rsa"])
  func aMessageOverTheSocketsLimitIsToldAsTooLongWhereverItsFileIs(_ name: String) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let path = sample.folder + "/" + name
    try await Self.runHook(try Self.message(of: Self.mostBytes + 1, to: path), bench)
    #expect(try await Self.list(bench) == Self.tooLong)
    #expect(sample.asked.value.isEmpty && bench.askedForProjects == 0, "Kage looked at a place")
    #expect(!bench.wasTold)
    let note = try #require(bench.queries.value.last)
    #expect(Set(note.keys) == ["query", "surfaceID", "tool", "wait"])
    #expect(note["query"] == "claude-change-too-long" && note["tool"] == "Write")
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test(.timeLimit(.minutes(1))) func aMessageOfExactlyTheSocketsLimitReachesKage() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    try await Self.runHook(try Self.message(of: Self.mostBytes, to: sample.folder + "/.env"), bench)
    #expect(bench.wasTold && bench.askedForProjects > 0)
    #expect(try await Self.list(bench) == Self.today)
  }

  nonisolated enum Size: String, CaseIterable, Sendable {
    case lines
    case bytes
    case file
  }

  /// A change of exactly the size that fits, or of one more.
  private static func change(_ size: Size, over: Int, at path: String) throws -> Data {
    switch size {
    case .lines: return try write(String(repeating: "x\n", count: 400 + over), to: path)
    case .bytes: return try write(String(repeating: "x", count: 32_768 - path.utf8.count + over), to: path)
    case .file:
      let most = 1_048_576
      try Data(("one\n" + String(repeating: "y\n", count: most / 2 - 2) + (over == 0 ? "" : "z")).utf8)
        .write(to: URL(filePath: path))
      return try JSONSerialization.data(
        withJSONObject: ClaudeChangeProject.message(
          "Edit", ["file_path": path, "old_string": "one", "new_string": "two", "replace_all": false]))
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Size.allCases)
  func oneMoreThanFitsOnACardIsToldAsTooLong(_ size: Size) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let fits = try Self.change(size, over: 0, at: sample.folder + "/fits.txt")
    let words = size == .file ? "approve Update: a.txt" : "approve Write: a.txt"
    let (hook, request) = try await bench.request {
      try bench.claudeAsksToWrite(words)
      return try bench.startHook(fits)
    }
    #expect(request.change != nil)
    hook.stop()
    _ = await hook.exit()
    let tooLong = try Self.change(size, over: 1, at: sample.folder + "/more.txt")
    try await Self.runHook(tooLong, bench, words: words)
    #expect(try await Self.list(bench) == Self.tooLong.replacing("approve Write: a.txt", with: words))
  }

  @Test(.timeLimit(.minutes(2)), arguments: Size.allCases)
  func aGuardedFileIsNeverToldAsTooLong(_ size: Size) throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let made = sample.made
    for folder in ["home/other", "home/Desktop/app", "home/project/.hidden"] { try made.scratch.makeDirectory(folder) }
    let (project, desktop) = (made.project, made.home + "/Desktop/app")
    for (path, folder) in [
      (project + "/.env", project), (project + "/.hidden/a.txt", project), (project + "/id_rsa", project),
      (made.home + "/other/a.txt", project), (desktop + "/a.txt", desktop),
    ] {
      let message = try Self.change(size, over: 1, at: path)
      let problem = try #require(sample.read(message, folder).problem, "\(path)")
      #expect(!problem.isTooLong, "\(path): \(problem.words)")
    }
    let message = try Self.change(size, over: 1, at: project + "/a.txt")
    #expect(sample.read(message, project).problem?.isTooLong == true)
  }

  @Test func onlyTheTwoWordsForSizeAreTooLong() {
    for silence in ClaudeFileChange.Silence.allCases {
      let problem = ClaudeChangeAccess.Problem(silence)
      #expect(problem.words == silence.rawValue)
      #expect(problem.isTooLong == [.tooLong, .tooLarge].contains(silence), "\(silence)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ClaudeFileChange.Silence.allCases)
  func everyOtherReasonGivesTheListOfBefore(_ silence: ClaudeFileChange.Silence) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    bench.reads = { _, _ in .failure(ClaudeChangeAccess.Problem(silence)) }
    try await Self.runHook(try Self.write("x\n", to: sample.folder + "/a.txt"), bench)
    let isSize = silence == .tooLong || silence == .tooLarge
    #expect(try await Self.list(bench) == (isSize ? Self.tooLong : Self.today))
    #expect(bench.queries.value.contains { $0["query"] == "claude-change-too-long" } == isSize)
  }

  /// The hook of a prompt that is over can still run when the next one is open.
  @Test(.timeLimit(.minutes(2)), arguments: ["later", "missing", "a word"])
  func aHookThatCantTellThatThePromptIsItsOwnSaysNothingNew(_ since: String) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let message = try Self.write(String(repeating: "x\n", count: 401), to: sample.folder + "/a.txt")
    let time: Any? = since == "later" ? Date.now.addingTimeInterval(600) : since == "missing" ? nil : since
    try await Self.runHook(message, bench, since: time)
    #expect(bench.wasTold)
    #expect(try await Self.list(bench) == Self.today)
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["a report", "the same report", "the switch", "the tab"])
  func whatHappensBeforeTheNoteKeepsItAway(_ what: String) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    var isOn = true
    let bench = try ClaudeHookBench(isOn: false, allowsChanges: { isOn })
    defer { bench.remove() }
    bench.sample = sample
    bench.reads = { _, _ in .failure(ClaudeChangeAccess.Problem(.tooLong)) }
    bench.afterTheAsk = {
      switch what {
      case "a report": bench.reports("approve Write: b.txt")
      case "the same report": bench.reports("approve Write: a.txt")
      case "the switch": isOn = false
      default: bench.ownsTheTab = false
      }
    }
    try await Self.runHook(try Self.write("x\n", to: sample.folder + "/a.txt"), bench)
    (isOn, bench.ownsTheTab) = (true, true)
    #expect(bench.queries.value.last?["query"] == "claude-change-too-long", "Kage never got the note")
    let words = what == "a report" ? "approve Write: b.txt" : "approve Write: a.txt"
    #expect(try await Self.list(bench) == Self.today.replacing("approve Write: a.txt", with: words))
  }

  @Test(.timeLimit(.minutes(1))) func theWordIsOnlyForAnAppThatAsksAndForTheKageThatHasTheTab() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    bench.reads = { _, _ in .failure(ClaudeChangeAccess.Problem(.tooLong)) }
    try await Self.runHook(try Self.write("x\n", to: sample.folder + "/a.txt"), bench)
    for params in [[:], ["commands": "1"], ["commands": "1", "changes": "1"]] {
      #expect(try await Self.list(bench, params) == Self.today)
    }
    #expect(try await Self.list(bench) == Self.tooLong)
    let elsewhere = try await ClaudeChangeSwitchTests.listJSON(
      Self.asksForReasons, bench.requests, bench.waits, ownsTab: false)
    let waiting = try DeviceClaudeRequestsWire.list(elsewhere).waiting
    #expect(waiting == ClaudeWaiting(kind: .permission, words: "approve Write: a.txt"))
  }
}
