import Foundation
import Testing

@testable import KageMobileKit

/// What the app asks of each Kage about approving plans, and what it does with what it didn't ask for.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatPlanApproveOldMacTests {
  private typealias Samples = PlanSamples

  /// The snapshot of 2.8.0 as its own keys and its encoder's order write it, tabs aside.
  private static let twoEight =
    #"{"kageVersion":"0","listsClaudesChanges":true,"listsClaudesCommands":true,"listsClaudesPlans":true,"#
    + #""machineName":"m","repositories":[],"schemaVersion":1,"tellsClaudesReasons":true,"workspaces":[]}"#

  private static func command(_ requests: ScriptedMac.Requests) -> String {
    DeviceGateRequest.requests(
      session: "supa-1", listsCommands: requests.listsCommands, listsChanges: requests.listsChanges,
      tellsReasons: requests.tellsReasons, listsPlans: requests.listsPlans, listsApprovals: requests.listsApprovals
    ).command
  }

  private static func arrived(_ says: [Bool?]) async throws -> ChatAnswerPhone {
    try await .arrived(
      listsCommands: says[0], listsChanges: says[1], tellsReasons: says[2], listsPlans: says[3],
      listsApprovals: says[4])
  }

  @Test
  func theAppAsksForApprovalsOnlyWhereTheMacSaysItKnowsAllTheWords() async throws {
    let plans = "kage1 requests supa-1 commands changes reasons plans"
    for (says, asks) in [
      ([true, true, true, true, true], plans + " approvals"), ([true, true, true, true, nil], plans),
      ([true, true, true, true, false], plans),
      ([true, true, true, nil, true], "kage1 requests supa-1 commands changes reasons"),
      ([true, true, nil, true, true], "kage1 requests supa-1 commands changes"),
      ([true, nil, true, true, true], "kage1 requests supa-1 commands changes reasons"),
      ([nil, true, true, true, true], "kage1 requests supa-1 commands changes reasons"),
    ] as [([Bool?], String)] {
      let phone = try await Self.arrived(says)
      #expect(phone.studio.requests.map(Self.command) == [asks], "\(says)")
    }
  }

  @Test
  func thePublishedKageIsAskedWhatBuildFiveAsks() async throws {
    let snapshot = try JSONDecoder().decode(MacSnapshot.self, from: Data(Self.twoEight.utf8))
    let phone = try await Self.arrived([
      snapshot.listsClaudesCommands, snapshot.listsClaudesChanges, snapshot.tellsClaudesReasons,
      snapshot.listsClaudesPlans, snapshot.listsPlanApprovals,
    ])
    #expect(phone.studio.requests.map(Self.command) == ["kage1 requests supa-1 commands changes reasons plans"])
  }

  @Test
  func aModeTheAppDidNotAskForIsNotHeard() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithPlans()
    await phone.list([Samples.approvable()])
    #expect(phone.card?.request == Samples.request(1))
    await phone.settleWhole()
    await phone.tapApprove()
    await phone.list([Samples.approvable(.alwaysAsks)])
    await phone.settleWhole()
    await phone.tapApprove(.alwaysAsks)
    #expect(phone.sent.isEmpty)
    #expect(phone.card?.modeWasChanged == false)
  }

  @Test(arguments: [
    "", #","approval":{"reason":"onlyOnTheMac"}"#, #","approval":{"mode":"plan"}"#, #","approval":{"mode":"dontAsk"}"#,
    #","approval":{"mode":"bypassPermissions"}"#, #","approval":{"reason":"tooEarly"}"#, #","approval":{}"#,
    #","approval":{"mode":"auto","reason":"untried"}"#, #","approval":"auto""#,
    #","approval":{"reason":"untried","version":"2.1.360"}"#,
  ])
  func withoutAKnownOfferNothingIsApproved(_ approval: String) async throws {
    let phone = try await ChatAnswerPhone.arrivedWithApprovals()
    let line =
      ##"{"requests":[{"id":"AAAAAAAA-0000-4000-8000-000000000001","plan":{"text":"# Tidy up""## + approval + "}}]}"
    let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
    await phone.list(list.requests, waiting: list.waiting)
    #expect(phone.card?.request.plan?.text == "# Tidy up")
    await phone.settleWhole()
    for mode in ClaudeModeAfterPlan.allCases { await phone.tapApprove(mode) }
    await phone.tapAllow()
    #expect(phone.sent.isEmpty)
    await phone.write("Leave it.")
    await phone.tapSendBack()
    #expect(phone.decisions == [.deny(words: "Leave it.")])
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func theLiveConnectionAsksForApprovalsOnlyWhenItIsTold(_ listsApprovals: Bool) async throws {
    let session = try await LiveSession(writing: [])
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    var lists = link.requests(session.name, true, true, true, true, listsApprovals).makeAsyncIterator()
    #expect(try await lists.next() == ClaudeRequestList())
    let asked = try AskedOfKage().requests.filter {
      $0["query"] as? String == "claude-requests"
        && ($0["surfaceID"] as? String)?.uppercased() == session.name.dropFirst("supa-".count).uppercased()
    }
    #expect(!asked.isEmpty)
    #expect(asked.allSatisfy { $0["plans"] as? String == "1" }, "\(asked)")
    #expect(asked.allSatisfy { ($0["approvals"] as? String == "1") == listsApprovals }, "\(asked)")
    await link.close()
    try await session.end()
  }
}
