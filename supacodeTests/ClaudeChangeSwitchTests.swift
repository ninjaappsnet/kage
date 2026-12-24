import ComposableArchitecture
import ConcurrencyExtras
import Darwin
import Foundation
import Sharing
import Testing

@testable import supacode

@MainActor
struct ClaudeChangeSwitchTests {
  private typealias Samples = ClaudeQuestionSamples

  private static func bytes(_ client: Int32) async throws -> Data {
    let end = FileHandle(fileDescriptor: client, closeOnDealloc: true)
    var reply = Data()
    for try await byte in end.bytes { reply.append(byte) }
    return reply
  }

  private static func json(_ reply: Data) throws -> [String: Any]? {
    reply.isEmpty ? nil : try JSONSerialization.jsonObject(with: reply) as? [String: Any]
  }

  private static func answered(_ client: Int32) async throws -> [String: Any]? { try json(await bytes(client)) }

  private static func connection() throws -> (kage: Int32, client: Int32) {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    return (ends[0], ends[1])
  }

  private static func ask(
    _ query: ClaudeRequestQuery, _ params: [String: String], _ requests: ClaudeRequests
  ) async throws -> [String: Any]? {
    let ends = try connection()
    ClaudeRequestRuntime.respond(
      query, params: params.merging(["surfaceID": Samples.tab.uuidString]) { $1 }, clientFD: ends.kage,
      requests: requests, waits: ClaudeWaits(), ownsTab: { _ in true }, project: { _ in nil })
    return try await answered(ends.client)
  }

  private static func params(_ sample: ClaudeChangeSample, _ id: UUID = UUID()) throws -> [String: String] {
    [
      "surfaceID": Samples.tab.uuidString, "id": id.uuidString, "tool": sample.isNew ? "Write" : "Edit",
      "message": try #require(String(bytes: sample.message, encoding: .utf8)),
    ]
  }

  @Test(arguments: 0..<8) func eachSwitchOpensItsOwnKindAlone(_ switches: Int) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let (questions, commands, changes) = (switches & 1 != 0, switches & 2 != 0, switches & 4 != 0)
    let requests = ClaudeRequests(
      isOn: { questions }, allowsCommands: { commands }, allowsChanges: { changes })
    let says = (try await Self.ask(.owner, [:], requests)?["data"] as? [[String: String]])?.first ?? [:]
    let expected = [("mayAnswer", questions), ("mayAnswerCommands", commands), ("mayAnswerChanges", changes)]
    #expect(Set(says.keys) == Set(expected.filter(\.1).map(\.0)))
    let hooks = (FakeHookConnection(), FakeHookConnection(), FakeHookConnection())
    let input = Samples.input(Samples.colour)
    #expect(requests.ask(id: UUID(), tab: Samples.tab, input: input, from: hooks.0.connection) == questions)
    let command = ClaudeCommandSamples.command
    #expect(requests.ask(id: UUID(), tab: Samples.tab, command: command, from: hooks.1.connection) == commands)
    let change = try sample.access()
    #expect(requests.ask(id: UUID(), tab: Samples.tab, change: change, from: hooks.2.connection) == changes)
    let listed = requests.list(tab: Samples.tab, withCommands: true, withChanges: true)
    #expect(listed.contains { !$0.questions.isEmpty } == questions)
    #expect(listed.contains { $0.command != nil } == commands)
    #expect(listed.contains { $0.change != nil } == changes)
  }

  @Test func onlyAnAppThatAsksIsShownAChange() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = ClaudeRequests(isOn: { false }, allowsCommands: { true }, allowsChanges: { true })
    let change = try requests.ask(sample, from: FakeHookConnection())
    let command = UUID()
    #expect(
      requests.ask(
        id: command, tab: Samples.tab, command: ClaudeCommandSamples.command, from: FakeHookConnection().connection))
    #expect(requests.list(tab: Samples.tab).isEmpty)
    #expect(requests.list(tab: Samples.tab, withCommands: true).map(\.id) == [command])
    #expect(requests.list(tab: Samples.tab, withCommands: true, withChanges: true).map(\.id) == [change, command])
    #expect(requests.list(tab: Samples.otherTab, withCommands: true, withChanges: true).isEmpty)
  }

  @Test func noChangeIsAllowedOnceTheSwitchIsOff() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    var isOn = true
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { isOn })
    let (hook, other) = (FakeHookConnection(), FakeHookConnection())
    let id = try requests.ask(sample, from: hook)
    let command = UUID()
    #expect(
      requests.ask(id: command, tab: Samples.tab, command: ClaudeCommandSamples.command, from: other.connection))
    isOn = false
    let allow = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow)
    #expect(requests.answer(allow, tab: Samples.tab) == .closed)
    #expect(hook.answers.isEmpty && hook.wasClosed && !other.wasClosed)
    #expect(requests.list(tab: Samples.tab, withCommands: true, withChanges: true).map(\.id) == [command])
    isOn = true
    #expect(requests.answer(allow, tab: Samples.tab) == .closed)
  }

  @Test func onlyADecisionFitsAChange() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = ClaudeRequests(isOn: { true }, allowsChanges: { true })
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    let answers = [
      ClaudeRequestAnswer.red(id), ClaudeRequestAnswer(request: id, tap: UUID(), choices: []),
      ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny(words: "a\u{1B}[2J")),
    ]
    for answer in answers { #expect(requests.answer(answer, tab: Samples.tab) == .refused) }
    #expect(hook.answers.isEmpty && !hook.wasClosed)
  }

  @Test(.timeLimit(.minutes(1))) func turningChangesOffClosesOnlyChangesAtOnce() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      @Shared(.allowsClaudesCommandsFromDevices) var commands
      @Shared(.allowsClaudesChangesFromDevices) var changes
      #expect(!changes)
      $commands.withLock { $0 = true }
      let requests = ClaudeRequests.followingTheSwitches()
      let command = FakeHookConnection()
      let access = try sample.access()
      #expect(!requests.ask(id: UUID(), tab: Samples.tab, change: access, from: command.connection))
      $changes.withLock { $0 = true }
      let (closed, close) = AsyncStream<Void>.makeStream()
      let hook = ClaudeHookConnection(isThere: { true }, answer: { _ in }, close: { close.finish() })
      try #require(requests.ask(id: UUID(), tab: Samples.tab, change: access, from: hook))
      let sampleCommand = ClaudeCommandSamples.command
      #expect(requests.ask(id: UUID(), tab: Samples.tab, command: sampleCommand, from: command.connection))
      $changes.withLock { $0 = false }
      for await _ in closed {}
      #expect(!command.wasClosed)
      #expect(!requests.mayAnswer(.change) && requests.mayAnswer(.command))
    }
  }

  /// Whether Kage lists the change its hook hands over, and never answers the hook then.
  private static func lists(
    _ sample: ClaudeChangeSample, _ requests: ClaudeRequests, project: @escaping (UUID) -> String?,
    whileReading: @escaping @Sendable () -> Void = {}
  ) async throws -> Bool {
    let ends = try connection()
    let read = sample.read
    ClaudeRequestRuntime.respond(
      .ask, params: try params(sample), clientFD: ends.kage, requests: requests, waits: ClaudeWaits(),
      changes: { message, project in
        whileReading()
        return read(message, project)
      },
      ownsTab: { _ in true }, project: project)
    let reply = LockIsolated<Data?>(nil)
    Task {
      let whole = try await bytes(ends.client)
      reply.setValue(whole)
    }
    while reply.value == nil {
      if !requests.list(tab: Samples.tab, withCommands: true, withChanges: true).isEmpty {
        requests.closeAll()
        return true
      }
      try await ClaudeHookBench.pause(0.02)
    }
    #expect(try json(try #require(reply.value))?["ok"] as? Bool == false)
    return false
  }

  @Test(.timeLimit(.minutes(1))) func aChangeInTheTabsProjectIsListed() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let project = sample.made.project
    let isListed = try await Self.lists(sample, requests, project: { $0 == Samples.tab ? project : nil })
    #expect(isListed)
  }

  /// The switch can go off between the hook's two questions.
  @Test(.timeLimit(.minutes(1))) func withTheSwitchOffNoFileIsRead() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let wasRead = LockIsolated(false)
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { false })
    let project = sample.made.project
    let isListed = try await Self.lists(
      sample, requests, project: { _ in project }, whileReading: { wasRead.setValue(true) })
    #expect(!wasRead.value && !isListed)
    #expect(sample.asked.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func theSwitchCountsAlsoAfterTheCardWasWorkedOut() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let isOn = LockIsolated(true)
    let wasRead = LockIsolated(false)
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { isOn.value })
    let project = sample.made.project
    let isListed = try await Self.lists(
      sample, requests, project: { _ in project },
      whileReading: {
        wasRead.setValue(true)
        isOn.setValue(false)
      })
    #expect(wasRead.value && !isListed)
    isOn.setValue(true)
    #expect(requests.list(tab: Samples.tab, withCommands: true, withChanges: true).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aTabThatLeftWhileTheCardWasWorkedOutGetsNone() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let wasRead = LockIsolated(false)
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let project = sample.made.project
    let isListed = try await Self.lists(
      sample, requests, project: { _ in wasRead.value ? nil : project },
      whileReading: { wasRead.setValue(true) })
    #expect(wasRead.value && !isListed)
  }

  /// Kage must notice a hook that ends while its card is still worked out, or the card keeps its buttons for good.
  @Test(.timeLimit(.minutes(1))) func aHookThatEndsWhileItsCardIsWorkedOutIsNotListed() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let ends = try Self.connection()
    let (read, project) = (sample.read, sample.made.project)
    let id = UUID()
    let wasRead = LockIsolated(false)
    ClaudeRequestRuntime.respond(
      .ask, params: try Self.params(sample, id), clientFD: ends.kage, requests: requests, waits: ClaudeWaits(),
      changes: { message, project in
        close(ends.client)
        wasRead.setValue(true)
        return read(message, project)
      },
      ownsTab: { _ in true }, project: { _ in project })
    for _ in 0..<25 {
      #expect(requests.list(tab: Samples.tab, withCommands: true, withChanges: true).isEmpty)
      try await ClaudeHookBench.pause(0.02)
    }
    #expect(wasRead.value)
    let allow = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow)
    #expect(requests.answer(allow, tab: Samples.tab) == .closed)
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["no project", "another project", "Monitor"])
  func whatKageCantReadStaysOnTheMac(_ what: String) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { true })
    let ends = try Self.connection()
    var params = try Self.params(sample)
    if what == "Monitor" { params["tool"] = what }
    let project = what == "no project" ? nil : sample.made.project + (what == "another project" ? "/other" : "")
    ClaudeRequestRuntime.respond(
      .ask, params: params, clientFD: ends.kage, requests: requests, waits: ClaudeWaits(), changes: sample.read,
      ownsTab: { _ in true }, project: { _ in project })
    #expect(try await Self.answered(ends.client)?["ok"] as? Bool == false)
    #expect(requests.list(tab: Samples.tab, withCommands: true, withChanges: true).isEmpty)
  }

  static func listJSON(
    _ params: [String: String], _ requests: ClaudeRequests, _ waits: ClaudeWaits, ownsTab: Bool = true
  ) async throws -> Data {
    let ends = try connection()
    ClaudeRequestRuntime.respond(
      .list, params: params.merging(["surfaceID": Samples.tab.uuidString]) { $1 }, clientFD: ends.kage,
      requests: requests, waits: waits, ownsTab: { _ in ownsTab }, project: { _ in nil })
    let reply = try await answered(ends.client)
    return Data(try #require((reply?["data"] as? [[String: String]])?.first?["json"]).utf8)
  }

  private static func list(
    _ params: [String: String], _ requests: ClaudeRequests, _ waits: ClaudeWaits
  ) async throws -> ClaudeRequestList {
    try DeviceClaudeRequestsWire.list(try await listJSON(params, requests, waits))
  }

  @Test(.timeLimit(.minutes(1))) func aChangeWithoutACardIsToldAsWaitingAfterTheHeadStart() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    var now = ContinuousClock.now
    let waits = ClaudeWaits(now: { now })
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "Edit: a.txt"),
      tab: Samples.tab)
    let waiting = ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission, words: "Edit: a.txt"))
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let both = ["commands": "1", "changes": "1"]
    #expect(try await Self.list([:], requests, waits) == waiting)
    #expect(try await Self.list(["commands": "1"], requests, waits) == waiting)
    #expect(try await Self.list(both, requests, waits) == ClaudeRequestList())
    now += ClaudeWaits.headStartOfTheHook
    #expect(try await Self.list(both, requests, waits) == waiting)
    let id = try requests.ask(sample, from: FakeHookConnection())
    #expect(
      try await Self.list(both, requests, waits)
        == ClaudeRequestList(requests: [ClaudeRequest(id: id, change: sample.change)]))
    #expect(try await Self.list(["commands": "1"], requests, waits) == waiting)
  }

  @Test func theWordsInSettingsAreTheAgreedOnes() {
    #expect(ClaudeChangesSettingsSection.name == "Allow Claude's file changes from your devices")
    #expect(
      ClaudeChangesSettingsSection.help
        == "Show the file changes Claude asks permission for in the Kage app, to allow or refuse them there")
    let first = """
      When Claude asks for permission to change or create a file, Kage reads that file on this Mac and sends the Kage \
      app on your paired devices its full path, every line that goes or comes, and three lines around each change. \
      Allow Once lets Claude make that one change on this Mac. Don't Allow refuses it. Both work only while typing is \
      unlocked on the device: that takes Face ID, and it locks again 5 minutes after the last use. No lasting \
      permission is ever given. The prompt also stays in the terminal, and whichever answer comes first counts.
      """
    let off = """
      After you turn this off, Kage reads no file for this and sends none of its lines, and no file change can be \
      allowed from a device any more; one you allowed before still happens. A notification, on a device where you \
      turned them on, names the file in Claude's own words either way.
      """
    let second = """
      Decided on this Mac or in the terminal, as before: hidden files and files that look like keys, files outside the \
      tab's project, plans, and every project on another disk or in a folder macOS guards, such as Desktop, Documents, \
      Downloads and iCloud Drive; on a Mac whose home folder isn't a plain folder in /Users, every file change. So is \
      everything while Claude isn't asking each time (plan or accept edits mode), and in terminals opened before you \
      turned this on.
      """
    let tooLong = """
      Changes that are too long are also decided on this Mac or in the terminal: more than 400 lines or 32 KB to \
      show, a file over 1 MB, or more than 64 KB in Claude's message to Kage, which a change of 58 to 61 KB of text \
      already is. For these the app says that the change is too long.
      """
    #expect(ClaudeChangesSettingsSection.explanation == [first, off, second, tooLong])
    #expect(
      ClaudeAnswersSettingsSection.explanation.contains(
        """
        This switch is only about questions: commands and file changes each have their own below, and plans and every \
        other permission are decided on this Mac or in the terminal.
        """))
  }

  @Test func theLimitsInSettingsAreTheOnesInTheCode() throws {
    let kilobyte = 1024
    let words = ClaudeChangesSettingsSection.explanation.joined(separator: " ")
    for limit in [
      "more than \(ClaudeFileChange.mostRows) lines or \(ClaudeFileChange.longestDrawn / kilobyte) KB to show",
      "a file over \(ClaudeFileChange.largestFile / kilobyte / kilobyte) MB",
      "more than \(ClaudeRequestQuery.mostBytes / kilobyte) KB in Claude's message to Kage",
    ] {
      #expect(words.contains(limit), "\(limit)")
    }
    let source = try String(
      contentsOf: KageSources.root.appending(
        path: "supacode/Features/ClaudeRequests/ClaudeAnswersSettingsSection.swift"), encoding: .utf8)
    for number in ["400 lines", "32 KB", "1 MB", "64 KB"] {
      #expect(!source.contains(number), "\(number) is written out")
    }
  }

  /// How many whole kilobytes of a text are the first that no longer fit into one message to Kage.
  private static func firstTooLong(_ sample: String) throws -> Int {
    let kilobyte = 1024
    for size in 1...100 {
      let bytes = Array(repeatElement(Array(sample.utf8), count: size * kilobyte / sample.utf8.count + 1).joined())
      let content = try #require(String(bytes: bytes.prefix(size * kilobyte), encoding: .utf8))
      var message = ClaudeChangeProject.message(
        "Write", ["file_path": "/Users/someone/project/new.txt", "content": content])
      message["session_id"] = Samples.tab.uuidString
      message["transcript_path"] = "/Users/someone/.claude/projects/-Users-someone-project/\(Samples.tab).jsonl"
      let json = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
      let query = [
        "query": ClaudeRequestQuery.ask.rawValue, "surfaceID": Samples.tab.uuidString, "id": Samples.tab.uuidString,
        "tool": "Write", "message": try #require(String(bytes: json, encoding: .utf8)),
      ]
      if try JSONSerialization.data(withJSONObject: query).count > ClaudeRequestQuery.mostBytes { return size }
    }
    return 0
  }

  @Test func theSizesOfTextInSettingsAreMeasured() throws {
    let (source, prose) = (try Self.firstTooLong(MadeUpTexts.source), try Self.firstTooLong(MadeUpTexts.prose))
    let words = ClaudeChangesSettingsSection.explanation.joined(separator: " ")
    #expect(words.contains("which a change of \(source) to \(prose) KB of text already is"), "\(source) to \(prose)")
  }

  @Test func whatTurningTheCommandsSwitchOffDoesIsAParagraphOfItsOwn() {
    let first = """
      When Claude asks for permission to run a shell command, the Kage app shows the whole command, the folder it runs \
      in and what Claude says about it. Allow Once lets Claude run that one command on this Mac, with everything you \
      may do here. Don't Allow refuses it. Both work only while typing is unlocked on the device: that takes Face ID, \
      and it locks again 5 minutes after the last use. No lasting permission is ever given. The prompt also stays in \
      the terminal, and whichever answer comes first counts. This works only while Claude asks each time: in its other \
      modes, such as plan or accept edits, the app only says what Claude wants and offers the terminal, as before. It \
      also needs Claude started in terminals you open from now on.
      """
    let off = """
      After you turn this off, no command can be allowed from a device any more; one you allowed before still runs.
      """
    #expect(ClaudeCommandsSettingsSection.explanation == [first, off])
  }
}
