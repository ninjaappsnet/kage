import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A made-up change goes from the hook through Kage and the gate to a device and its answer back. Afterwards its path
/// and its text are nowhere: not in what Kage and the gate wrote out or logged, not in a file of the home.
@MainActor
@Suite(.serialized)
struct ChangeCardLeavesNoTraceTests {
  private typealias Traces = CommandLeavesNoTraceTests

  private struct Secret {
    /// Part of the project's path, so also of the path of every file in it.
    let folder: String
    let name = "kagefile\(UUID().uuidString.prefix(8))"
    let old = "kageold\(UUID().uuidString.prefix(8))"
    let new = "kagenew\(UUID().uuidString.prefix(8))"
    let words = "kagewords\(UUID().uuidString.prefix(8))"

    var all: [String] { [folder, name, old, new, words] }

    init(in sample: ClaudeChangeSample) { folder = URL(filePath: sample.made.scratch.path).lastPathComponent }

    func message(in sample: ClaudeChangeSample, named prefix: String = "") throws -> Data {
      let path = sample.folder + "/\(prefix)\(name).txt"
      try Data("one\n\(old)\n".utf8).write(to: URL(filePath: path))
      return try JSONSerialization.data(
        withJSONObject: ClaudeChangeProject.message(
          "Edit", ["file_path": path, "old_string": old, "new_string": new, "replace_all": false]))
    }
  }

  private static func ask(
    _ input: Data, on host: DeviceGateHost, _ requests: ClaudeRequests
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    while true {
      let hook = try Traces.startHook(input, on: host)
      while hook.isRunning {
        let open = requests.list(tab: ClaudeQuestionSamples.tab, withCommands: true, withChanges: true)
        if let request = open.first { return (hook, request) }
        try await ClaudeHookBench.pause(0.05)
      }
    }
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

  @Test(.timeLimit(.minutes(2)), arguments: [ClaudeAnswerReply.sent, .changed, .refused])
  func aChangeLeavesNoTrace(_ end: ClaudeAnswerReply) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    (host.claudeRequests, host.claudeChange) = (requests, sample)
    let device = try host.addDevice()
    try await host.startSession()
    let secret = Secret(in: sample)
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let (hook, request) = try await Self.ask(try secret.message(in: sample), on: host, requests)
      defer { hook.stop() }
      let kageWasTooSlow: Int32 = 69
      let command = "kage1 requests \(DeviceGateHost.session) commands changes"
      var list = try host.openGate(command, as: device, .view)
      defer { list.stop() }
      while await !list.waits(for: secret.new), await list.exitStatus() == kageWasTooSlow {
        list = try host.openGate(command, as: device, .view)
      }
      #expect(secret.all.dropLast().allSatisfy(list.holds))
      if end == .changed, let path = request.change?.place { try Data("else".utf8).write(to: URL(filePath: path)) }
      let decision = end == .refused ? ClaudeDecision.deny(words: secret.words) : .allow
      let line = try DeviceClaudeRequestsWire.line(
        ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: decision))
      let answering = try host.openGate("kage1 answer \(DeviceGateHost.session)", as: device, .typing)
      defer { answering.stop() }
      try answering.send(line)
      try answering.closeInput()
      #expect(await answering.waits(for: "\n"))
      #expect(try DeviceClaudeRequestsWire.reply(answering.bytes) == (end == .changed ? .changed : .sent))
      _ = await answering.exit()
      #expect(await hook.waits { !hook.bytes.isEmpty } == (end != .changed))
      #expect(await hook.exitStatus() == 0)
      try list.closeInput()
      _ = await list.exit()
      errors = [answering.errorText, list.errorText, hook.errorText]
    }
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
    #expect(try host.logEntries().contains { $0.action == "answer" })
  }

  @Test(.timeLimit(.minutes(1))) func aChangeKageLeavesToTheMacIsLoggedByTheReasonAlone() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    (host.claudeRequests, host.claudeChange) = (
      ClaudeRequests(isOn: { false }, allowsChanges: { true }), sample
    )
    let secret = Secret(in: sample)
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let hook = try Traces.startHook(try secret.message(in: sample, named: "."), on: host)
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
      errors = [hook.errorText]
    }
    #expect(written.contains(ClaudeFileChange.Silence.hiddenName.rawValue))
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [30_000, 70_000])
  func aChangeThatIsTooLongLeavesNothingButItsWord(_ length: Int) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let waits = ClaudeWaits()
    (host.claudeRequests, host.claudeChange, host.claudeWaits) = (requests, sample, waits)
    let device = try host.addDevice()
    try await host.startSession()
    let secret = Secret(in: sample)
    let content = String(repeating: secret.new + "\n", count: length / (secret.new.utf8.count + 1))
    let input = try JSONSerialization.data(
      withJSONObject: ClaudeChangeProject.message(
        "Write", ["file_path": sample.folder + "/\(secret.name).txt", "content": content]))
    let socket = host.root.appending(path: host.socketName).path(percentEncoded: false)
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      repeat {
        waits.report(
          ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "approve Write: x"),
          tab: ClaudeQuestionSamples.tab)
        let hook = try Traces.startHook(input, on: host)
        defer { hook.stop() }
        #expect(await !hook.waits { !hook.bytes.isEmpty })
        #expect(await hook.exitStatus() == 0)
        errors.append(hook.errorText)
        try #require(await TestKageSocket.hasHeardAll(at: socket))
      } while !host.queries.value.contains { $0["resource"] == "claude-change-too-long" }
      let kageWasTooSlow: Int32 = 69
      let command = "kage1 requests \(DeviceGateHost.session) commands changes reasons"
      var list = try host.openGate(command, as: device, .view)
      defer { list.stop() }
      while await !list.waits(for: "changeTooLong"), await list.exitStatus() == kageWasTooSlow {
        list = try host.openGate(command, as: device, .view)
      }
      #expect(list.holds("changeTooLong"), "\(String(bytes: list.bytes, encoding: .utf8) ?? "")")
      #expect(secret.all.allSatisfy { !list.holds($0) }, "the device was told more than the word")
      try list.closeInput()
      _ = await list.exit()
      errors.append(list.errorText)
    }
    try await Self.expectNoTrace(of: secret, host, written: written, errors: errors, since: start)
  }

  @Test func whatCarriesAChangeWritesNothing() throws {
    for name in [
      "supacode/ClaudeSession/ClaudeChange.swift", "supacode/DeviceGate/ClaudeChangeLastLook.swift",
      "supacode/Features/DeviceAccess/ClaudeChangeAccess.swift",
      "supacode/Features/ClaudeRequests/ClaudeRequests.swift",
      "supacode/DeviceGate/HostGateClaudeRequests.swift", "supacode-cli/Commands/HostClaudeRequestCommand.swift",
    ] {
      let text = try String(contentsOf: KageSources.root.appending(path: name), encoding: .utf8)
      for token in [
        "Logger", "print(", "NSLog", "os_log", "UserDefaults", "write(to", "createFile", "Pasteboard", "FileManager",
      ] {
        #expect(!text.contains(token), "\(name) has \(token)")
      }
    }
  }
}
