import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Sharing
import Testing

@testable import supacode

/// Approving a plan through the real gate, with Kage's own dispatch and hooks that are made up.
@MainActor
@Suite(.serialized)
struct DeviceGateApprovalTests {
  private typealias Plans = ClaudePlanSamples

  private nonisolated static let session = DeviceGateHost.session
  private nonisolated static let asksForPlans = "kage1 requests \(session) commands changes reasons plans"
  private nonisolated static let asksForApprovals = asksForPlans + " approvals"
  private nonisolated static let answers = "kage1 answer \(session)"
  private static let tab = ClaudeQuestionSamples.tab

  private struct Bench {
    let host: DeviceGateHost
    let kage: ApprovingKage
    let sample: ClaudePlanFileSample
    let device: PairedDevice

    func shutdown() {
      host.shutdown()
      sample.remove()
    }

    func reply(_ answer: ClaudeRequestAnswer) async throws -> String {
      let run = try await host.answerClaude(DeviceClaudeRequestsWire.line(answer), as: device)
      return try sorted(Data(run.output.utf8))
    }

    func list(_ command: String) async throws -> String {
      try sorted(await host.firstList(command, as: device))
    }

    private func sorted(_ json: Data) throws -> String {
      let object = try JSONSerialization.jsonObject(with: json)
      let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
      return try #require(String(bytes: data, encoding: .utf8))
    }
  }

  private static func bench(_ mode: ClaudeModeAfterPlan? = .auto) async throws -> Bench {
    let host = try DeviceGateHost()
    let kage = ApprovingKage(mode)
    host.claudeRequests = kage.requests
    let device = try host.addDevice()
    try await host.startSession()
    return Bench(host: host, kage: kage, sample: try ClaudePlanFileSample(), device: device)
  }

  private static func line(_ id: UUID, _ approval: String) throws -> String {
    let text = try #require(String(bytes: try JSONEncoder().encode(Plans.text), encoding: .utf8))
    return #"{"requests":[{"id":"\#(id.uuidString)","plan":{\#(approval)"text":\#(text)}}]}"#
  }

  @Test func theWordForApprovalsComesOnlyAfterTheFourOthers() throws {
    let request = try DeviceGateRequest.parse(Self.asksForApprovals).get()
    #expect(
      request
        == .requests(
          session: Self.session, listsCommands: true, listsChanges: true, tellsReasons: true, listsPlans: true,
          listsApprovals: true))
    #expect(request.command == Self.asksForApprovals)
    #expect(request.target == Self.session && request.action.neededAccess == .view)
    for wrong in [
      "approvals", "plans approvals", "commands changes reasons approvals", "commands changes reasons approvals plans",
      "commands changes reasons plans approvals approvals", "commands changes reasons plans Approvals",
    ] {
      #expect(DeviceGateRequest.parse("kage1 requests \(Self.session) \(wrong)") == .failure(.malformed), "\(wrong)")
    }
    let today = DeviceGateRequest.requests(
      session: Self.session, listsCommands: true, listsChanges: true, tellsReasons: true, listsPlans: true)
    #expect(today.command == Self.asksForPlans)
    #expect(try DeviceGateRequest.parse(Self.asksForPlans).get() == today)
  }

  @Test(.timeLimit(.minutes(2))) func onlyAnAppThatAsksHearsWhetherAPlanCanBeApproved() async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let id = try bench.kage.ask(try bench.sample.access(), from: FakeHookConnection())
    for (mode, approval) in [
      (.auto, #""approval":{"mode":"auto"},"#),
      (.alwaysAsks, #""approval":{"reason":"untried","version":"2.1.358"},"#),
      (.changesFiles, #""approval":{"mode":"acceptEdits"},"#), (nil, ""),
    ] as [(ClaudeModeAfterPlan?, String)] {
      (bench.kage.mode, bench.kage.tried) = (mode, mode == .changesFiles ? ["2.1.358"] : [])
      #expect(try await bench.list(Self.asksForApprovals) == Self.line(id, approval))
      #expect(try await bench.list(Self.asksForPlans) == Self.line(id, ""), "an app from before")
    }
    let asked = bench.host.queries.value.filter { $0["resource"] == "claude-requests" }
    let today = [
      "resource": "claude-requests", "surfaceID": Self.tab.uuidString, "commands": "1", "changes": "1", "reasons": "1",
      "plans": "1",
    ]
    let expected = [today, today.merging(["approvals": "1"]) { $1 }]
    #expect(Set(asked) == Set(expected))
  }

  @Test(.timeLimit(.minutes(1))) func aPlanKageCantLookAtSaysOnlyThat() async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let id = try bench.kage.ask(nil, from: FakeHookConnection())
    #expect(
      try await bench.list(Self.asksForApprovals) == Self.line(id, #""approval":{"reason":"onlyOnTheMac"},"#))
  }

  @Test(.timeLimit(.minutes(2))) func anApprovalNeedsTheTypingKeyAndTheChosenMode() async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let hook = FakeHookConnection()
    let id = try bench.kage.ask(try bench.sample.access(), from: hook)
    let approve = ClaudeRequestAnswer.approve(id)
    let viewing = try await bench.host.gate(
      Self.answers, as: bench.device, .view, input: DeviceClaudeRequestsWire.line(approve))
    #expect(viewing.status == 77 && viewing.output.isEmpty)
    let withoutAMode = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow)
    #expect(try await bench.reply(withoutAMode) == #"{"reply":"refused"}"#, "an app from before")
    bench.kage.mode = nil
    #expect(try await bench.reply(.approve(id)) == #"{"reply":"refused"}"#)
    bench.kage.mode = .auto
    #expect(try await bench.reply(.approve(id, .changesFiles)) == #"{"reply":"otherMode"}"#)
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(try await bench.reply(approve) == #"{"reply":"sent"}"#)
    #expect(hook.answers == [approve])
    let entries = try bench.host.logEntries().filter { $0.action == "answer" }
    #expect(!entries.isEmpty && entries.allSatisfy { $0.target == nil || $0.target == Self.session })
  }

  @Test(.timeLimit(.minutes(1))) func anApprovalOfAFileThatChangedIsTold() async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let hook = FakeHookConnection()
    let approve = ClaudeRequestAnswer.approve(try bench.kage.ask(try bench.sample.access(), from: hook))
    try bench.sample.put("else")
    #expect(try await bench.reply(approve) == #"{"reply":"changed"}"#)
    #expect(try await bench.reply(approve) == #"{"reply":"changed"}"#)
    #expect(hook.answers.isEmpty && hook.wasClosed)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      #""decision":"allow","mode":"bypassPermissions""#, #""decision":"allow","mode":"dontAsk""#,
      #""decision":"deny","words":"x","mode":"auto""#, #""decision":"allow","mode":null"#,
    ])
  func theGateHandsOnNoOtherMode(_ fields: String) async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let hook = FakeHookConnection()
    let id = try bench.kage.ask(try bench.sample.access(), from: hook).uuidString
    let line = Data(#"{"request":"\#(id)","tap":"\#(id)",\#(fields)}\#n"#.utf8)
    let run = try await bench.host.answerClaude(line, as: bench.device)
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(bench.host.queries.value.allSatisfy { $0["resource"] != "claude-answer" })
    #expect(hook.answers.isEmpty && !hook.wasClosed)
  }

  @Test func theSnapshotSaysThatThisKageTellsOfApprovals() throws {
    let inputs = HostSnapshotBuilder.Inputs(
      repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], kageVersion: "0", machineName: "m")
    let json = Data(try HostSnapshotBuilder.encodeJSON(HostSnapshotBuilder.build(inputs)).utf8)
    let snapshot = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
    #expect(snapshot["listsPlanApprovals"] as? Bool == true)
  }

  /// Every request there is, with words that name the switch, the choice and the file of tried versions.
  @Test(.timeLimit(.minutes(5))) func noRequestChangesTheSwitchTheChoiceOrTheVersions() async throws {
    let bench = try await Self.bench()
    defer { bench.shutdown() }
    let folder = bench.host.paths.folder
    let file = folder.appending(path: ClaudePlanVersions.name)
    try PlanVersionsFile.put(#"["2.1.358"]"#, at: file)
    let before = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      ClaudePlanSwitches.sendBack(true)
      ClaudePlanSwitches.approve(true)
      @Shared(.approvesClaudesPlansFromDevices) var approves
      @Shared(.claudesModeAfterApproval) var mode
      let words = [
        "approvesClaudesPlansFromDevices false", "claudesModeAfterApproval auto",
        "claude-plan-versions.json %5B%222.1.999%22%5D",
      ]
      for action in DeviceGateAction.allCases where action != .forgetDevice {
        for word in words.flatMap({ [$0, Self.session + " " + $0] }) {
          let input = Data((word + "\n").utf8)
          _ = try await bench.host.gate("kage1 \(action.rawValue) \(word)", as: bench.device, .typing, input: input)
          #expect(approves && mode == .alwaysAsks, "\(action) \(word)")
        }
      }
    }
    #expect(ClaudePlanVersions(folder: folder).all() == ["2.1.358"])
    let after = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
    #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
    #expect(after[.systemFileNumber] as? Int == before[.systemFileNumber] as? Int)
    #expect(try !FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).isEmpty)
  }
}
