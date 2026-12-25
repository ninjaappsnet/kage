import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A made-up plan goes from the hook through Kage and the gate to a device and the person's words back. Afterwards none
/// of it is anywhere: not in what Kage and the gate wrote out or logged, not in a file of the home.
@MainActor
@Suite(.serialized)
struct PlanLeavesNoTraceTests {
  private typealias Traces = CommandLeavesNoTraceTests

  private static let asksForPlans = "kage1 requests \(DeviceGateHost.session) commands changes reasons plans"
  private static let tab = ClaudeQuestionSamples.tab

  private struct Secret {
    let plan = "kageplan\(UUID().uuidString.prefix(8))"
    let place = "kageplace\(UUID().uuidString.prefix(8))"
    let field = "kagefield\(UUID().uuidString.prefix(8))"
    let words = "kagewords\(UUID().uuidString.prefix(8))"

    var all: [String] { [plan, place, field, words] }

    func message(_ text: String? = nil, more: [String: Any?] = [:]) throws -> Data {
      try ClaudePlanSamples.message(
        try ClaudePlanSamples.input(text ?? "# \(plan)\n", place: "/tmp/\(place).md", more: more))
    }
  }

  private struct Kage {
    let host: DeviceGateHost
    let requests: ClaudeRequests
    let waits: ClaudeWaits
  }

  private static func kage() throws -> Kage {
    let host = try DeviceGateHost()
    let (requests, waits) = (ClaudeRequests(isOn: { false }, sendsPlansBack: { true }), ClaudeWaits())
    (host.claudeRequests, host.claudeWaits) = (requests, waits)
    return Kage(host: host, requests: requests, waits: waits)
  }

  private static func expectNoTrace(
    of secret: Secret, _ host: DeviceGateHost, written: String, errors: [String], since start: Date
  ) async throws {
    let logged = try await Traces.logged(since: start)
    for word in secret.all {
      #expect(!written.contains(word), "Kage wrote it out")
      #expect(errors.allSatisfy { !$0.contains(word) }, "a command line tool wrote it out")
      #expect(logged.allSatisfy { !$0.contains(word) }, "it was logged")
    }
    let files = Traces.files(below: host.root, holding: secret.all)
    #expect(files.isEmpty, "\(files)")
  }

  static func ask(
    _ input: Data, on host: DeviceGateHost, _ requests: ClaudeRequests, lifetime: Double = 110
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    while true {
      let hook = try Traces.startHook(input, on: host, lifetime: lifetime)
      while hook.isRunning {
        if let request = requests.list(tab: tab, withPlans: true).first { return (hook, request) }
        try await ClaudeHookBench.pause(0.05)
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [ClaudeAnswerReply.sent, .refused])
  func aPlanLeavesNoTrace(_ end: ClaudeAnswerReply) async throws {
    let kage = try Self.kage()
    let (host, requests) = (kage.host, kage.requests)
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let secret = Secret()
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let (hook, request) = try await Self.ask(try secret.message(), on: host, requests)
      defer { hook.stop() }
      let (list, before) = try await Traces.openList(Self.asksForPlans, on: host, as: device, until: secret.plan)
      defer { list.stop() }
      #expect(list.holds(secret.plan))
      #expect(!list.holds(secret.place), "the device was told the file's place")
      let words = end == .sent ? secret.words : secret.words + String(repeating: "x", count: 4_000)
      let line = try DeviceClaudeRequestsWire.line(
        ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: .deny(words: words)))
      let answering = try host.openGate("kage1 answer \(DeviceGateHost.session)", as: device, .typing)
      defer { answering.stop() }
      try answering.send(line)
      try answering.closeInput()
      #expect(await answering.waits(for: "\n"))
      let reply = try DeviceClaudeRequestsWire.reply(answering.bytes)
      #expect(reply == end)
      _ = await answering.exit()
      if end == .refused { requests.closeAll() }
      #expect(await hook.waits { !hook.bytes.isEmpty } == (end == .sent))
      #expect(await hook.exitStatus() == 0)
      try list.closeInput()
      _ = await list.exit()
      errors = before + [answering.errorText, list.errorText, hook.errorText]
    }
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
    #expect(try host.logEntries().contains { $0.action == "answer" })
  }

  @Test(.timeLimit(.minutes(1))) func aFieldKageDoesNotKnowIsNamedNowhere() async throws {
    let kage = try Self.kage()
    let (host, requests) = (kage.host, kage.requests)
    defer { host.shutdown() }
    let secret = Secret()
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let hook = try Traces.startHook(try secret.message(more: [secret.field: secret.words]), on: host)
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
      errors = [hook.errorText]
    }
    #expect(requests.list(tab: Self.tab, withPlans: true).isEmpty)
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
  }

  @Test(.timeLimit(.minutes(2))) func aPlanThatIsTooLongLeavesNothingButItsWord() async throws {
    let kage = try Self.kage()
    let (host, waits) = (kage.host, kage.waits)
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let secret = Secret()
    let input = try secret.message(String(repeating: secret.plan + "\n", count: 401))
    let socket = host.root.appending(path: host.socketName).path(percentEncoded: false)
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      repeat {
        waits.report(
          ProgramStatusReport(
            state: .blocked, kind: .permission, app: "claude-code", message: ClaudePlanSamples.words),
          tab: Self.tab)
        let hook = try Traces.startHook(input, on: host)
        defer { hook.stop() }
        #expect(await !hook.waits { !hook.bytes.isEmpty })
        #expect(await hook.exitStatus() == 0)
        errors.append(hook.errorText)
        try #require(await TestKageSocket.hasHeardAll(at: socket))
      } while !host.queries.value.contains { $0["resource"] == "claude-change-too-long" }
      #expect(host.queries.value.allSatisfy { query in secret.all.allSatisfy { !query.values.joined().contains($0) } })
      let (list, before) = try await Traces.openList(Self.asksForPlans, on: host, as: device, until: "planTooLong")
      defer { list.stop() }
      #expect(list.holds("planTooLong"), "\(String(bytes: list.bytes, encoding: .utf8) ?? "")")
      #expect(secret.all.allSatisfy { !list.holds($0) }, "the device was told more than the word")
      try list.closeInput()
      _ = await list.exit()
      errors += before + [list.errorText]
    }
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
  }

  /// The ends the hook and the gate were started with, bytes already here, and the name of Kage's log. Everything
  /// else that reads or writes this way could be about the plan's file.
  private static let knownUses = [
    "supacode/Features/ClaudeRequests/ClaudeRequestRuntime.swift": [#"SupaLogger("ClaudeRequests")"#],
    "supacode/DeviceGate/HostGateClaudeRequests.swift": [
      "FileHandle(fileDescriptor: output, closeOnDealloc: false).write(contentsOf: data)",
      "line.append(contentsOf: buffer.prefix(count))",
    ],
    "supacode-cli/Commands/HostClaudeRequestCommand.swift": [
      "FileHandle.standardOutput.write(contentsOf: answer",
      "FileHandle.standardInput.read(upToCount: longestInput + 1)",
    ],
  ]

  @Test func whatCarriesAPlanWritesAndReadsNothing() throws {
    for name in [
      "supacode/ClaudeSession/ClaudePlan.swift", "supacode/ClaudeSession/ClaudeRequestWire.swift",
      "supacode/Features/ClaudeRequests/ClaudeRequests.swift", "supacode/Features/ClaudeRequests/ClaudeWaits.swift",
      "supacode/Features/ClaudeRequests/ClaudeRequestRuntime.swift",
      "supacode/Features/ClaudeRequests/ClaudeHookConnection.swift",
      "supacode/DeviceGate/DeviceClaudeRequests.swift", "supacode/DeviceGate/DeviceClaudeRequestsWire.swift",
      "supacode/DeviceGate/HostGateClaudeRequests.swift", "supacode-cli/Commands/HostClaudeRequestCommand.swift",
    ] {
      var text = try String(contentsOf: KageSources.root.appending(path: name), encoding: .utf8)
      for use in Self.knownUses[name] ?? [] {
        let around = text.components(separatedBy: use)
        #expect(around.count == 2, "\(name) has \(use) \(around.count - 1) times")
        text = around.joined()
      }
      for token in [
        "Logger", "print(", "NSLog", "os_log", "UserDefaults", "write(to", "createFile", "Pasteboard", "FileManager",
        "FileHandle", "contentsOf", "open(",
      ] {
        #expect(!text.contains(token), "\(name) has \(token)")
      }
    }
  }
}
