import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A made-up plan is approved from a device, for a hook that is no Claude's, or the approval is dropped or refused.
/// Afterwards none of the plan is anywhere but in its own file.
@MainActor
@Suite(.serialized)
struct PlanApprovalLeavesNoTraceTests {
  private typealias Plans = ClaudePlanSamples

  private static let asksForApprovals =
    "kage1 requests \(DeviceGateHost.session) commands changes reasons plans approvals"

  @Test(.timeLimit(.minutes(2)), arguments: [ClaudeAnswerReply.sent, .changed, .otherMode])
  func anApprovalLeavesNoTrace(_ end: ClaudeAnswerReply) async throws {
    let (text, name) = ("kageplan\(UUID().uuidString.prefix(8))", "kageplace\(UUID().uuidString.prefix(8))")
    let sample = try ClaudePlanFileSample("# \(text)\n")
    defer { sample.remove() }
    let file = sample.folder + "/\(name).md"
    try FileManager.default.moveItem(atPath: sample.path, toPath: file)
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let kage = ApprovingKage(.auto)
    (host.claudeRequests, host.claudePlans) = (kage.requests, sample.read)
    let device = try host.addDevice()
    try await host.startSession()
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let message = try Plans.message(try Plans.input("# \(text)\n", place: file))
      let (hook, request) = try await PlanLeavesNoTraceTests.ask(message, on: host, kage.requests)
      defer { hook.stop() }
      let (list, before) = try await host.openList(Self.asksForApprovals, as: device, until: text)
      defer { list.stop() }
      #expect(list.holds(#""mode":"auto""#), "the plan can't be approved")
      #expect(!list.holds(name), "the device was told the file's place")
      if end == .changed { try Data("# \(text), and more\n".utf8).write(to: URL(filePath: file)) }
      let answer = ClaudeRequestAnswer.approve(request.id, end == .otherMode ? .changesFiles : .auto)
      let answered = try await host.answerClaude(try DeviceClaudeRequestsWire.line(answer), as: device)
      #expect(try DeviceClaudeRequestsWire.reply(Data(answered.output.utf8)) == end)
      if end == .otherMode { kage.requests.closeAll() }
      #expect(await hook.waits { !hook.bytes.isEmpty } == (end == .sent))
      #expect(await hook.exitStatus() == 0)
      try list.closeInput()
      _ = await list.exit()
      errors = before + [answered.error, list.errorText, hook.errorText]
    }
    try await PlanLeavesNoTraceTests.expectNoTrace(
      of: [text, name], host, written: written, errors: errors, since: start)
    #expect(try host.logEntries().contains { $0.action == "answer" })
    #expect(try FileManager.default.contentsOfDirectory(atPath: sample.folder) == ["\(name).md"])
  }

  @Test func whatLooksAtAPlansFileWritesNothing() throws {
    for name in [
      "supacode/DeviceGate/ClaudePlanLastLook.swift", "supacode/DeviceGate/ClaudePlanVersions.swift",
      "supacode/Features/DeviceAccess/ClaudePlanApprovalAccess.swift",
      "supacode/Features/ClaudeRequests/ClaudePlanSwitches.swift",
      "supacode/Features/ClaudeRequests/ClaudePlanVersionsClient.swift",
    ] {
      let text = try String(contentsOf: KageSources.root.appending(path: name), encoding: .utf8)
      let writes = [
        "Logger", "print(", "NSLog", "os_log", "write(", "createFile", "Pasteboard", "O_WRONLY", "O_CREAT",
      ]
      for token in writes {
        #expect(!text.contains(token), "\(name) has \(token)")
      }
    }
  }
}
