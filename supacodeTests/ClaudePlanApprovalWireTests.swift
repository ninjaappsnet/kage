import Foundation
import Testing

@testable import supacode

struct ClaudePlanApprovalWireTests {
  private static let id = "2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A33"

  private static func json(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try #require(String(bytes: try encoder.encode(value), encoding: .utf8))
  }

  private static func answer(_ fields: String) throws -> ClaudeRequestAnswer {
    try DeviceClaudeRequestsWire.answer(Data(#"{"request":"\#(id)","tap":"\#(id)",\#(fields)}"#.utf8))
  }

  @Test func aModeIsClaudeCodesOwnWordAndThereAreThree() {
    #expect(ClaudeModeAfterPlan.allCases.map(\.rawValue) == ["default", "acceptEdits", "auto"])
  }

  @Test(arguments: [
    (ClaudePlanApproval.offered(.alwaysAsks), #"{"mode":"default"}"#),
    (.offered(.changesFiles), #"{"mode":"acceptEdits"}"#),
    (.offered(.auto), #"{"mode":"auto"}"#),
    (.untried(version: "2.1.360"), #"{"reason":"untried","version":"2.1.360"}"#),
    (.untried(version: nil), #"{"reason":"untried"}"#),
    (.onlyOnTheMac, #"{"reason":"onlyOnTheMac"}"#),
  ])
  func whatAPlanSaysOfApproving(_ approval: ClaudePlanApproval, _ json: String) throws {
    var plan = ClaudePlanSamples.plan
    plan.approval = approval
    let text = try Self.json(plan.text)
    #expect(try Self.json(plan) == #"{"approval":\#(json),"text":\#(text)}"#)
    #expect(try JSONDecoder().decode(ClaudePlan.self, from: Data(Self.json(plan).utf8)) == plan)
  }

  @Test func withoutAWordOnApprovingAPlanIsWrittenAsToday() throws {
    let text = try Self.json(ClaudePlanSamples.text)
    #expect(try Self.json(ClaudePlanSamples.plan) == #"{"text":\#(text)}"#)
  }

  /// A later Kage may know more; the card is then the one without a word on approving.
  @Test(arguments: [
    #"{"mode":"bypassPermissions"}"#, #"{"mode":"plan"}"#, #"{"reason":"later"}"#, "{}", "3", "null", #""auto""#,
    #"{"mode":"auto","reason":"untried"}"#,
  ])
  func aWordTheAppDoesNotKnowIsNone(_ approval: String) throws {
    let plan = try JSONDecoder().decode(ClaudePlan.self, from: Data(#"{"text":"x","approval":\#(approval)}"#.utf8))
    #expect(plan == ClaudePlan(text: "x"))
  }

  @Test(arguments: ClaudeModeAfterPlan.allCases) func anApprovalCarriesItsMode(_ mode: ClaudeModeAfterPlan) throws {
    let id = try #require(UUID(uuidString: Self.id))
    let approve = ClaudeRequestAnswer(request: id, tap: id, approvingWith: mode)
    #expect(
      try Self.json(approve)
        == #"{"decision":"allow","mode":"\#(mode.rawValue)","request":"\#(Self.id)","tap":"\#(Self.id)"}"#)
    #expect(try Self.answer(#""decision":"allow","mode":"\#(mode.rawValue)""#) == approve)
    #expect(approve.decision == .allow && approve.mode == mode)
    #expect(try Self.answer(#""decision":"allow""#).mode == nil)
  }

  @Test(arguments: [
    #""decision":"allow","mode":"bypassPermissions""#, #""decision":"allow","mode":"dontAsk""#,
    #""decision":"allow","mode":"plan""#, #""decision":"allow","mode":"Auto""#, #""decision":"allow","mode":"""#,
    #""decision":"allow","mode":1"#, #""decision":"allow","mode":null"#, #""decision":"deny","mode":"auto""#,
    #""decision":"allow","mode":"auto","words":"x""#, #""choices":[],"mode":"auto""#, #""mode":"auto""#,
  ])
  func nothingElseIsAnApproval(_ fields: String) {
    #expect(throws: DecodingError.self) { try Self.answer(fields) }
  }

  @Test func theReplyForAnotherModeIsAWordOfItsOwn() throws {
    #expect(try DeviceClaudeRequestsWire.reply(Data(#"{"reply":"otherMode"}"#.utf8)) == .otherMode)
  }

  @Test(arguments: ["2.1.358", "0.0.0", "10.20.30", "2.1.1234567890123456"])
  func aWholeVersionIsOne(_ version: String) {
    #expect(ClaudePlanApproval.isWholeVersion(version))
  }

  @Test(arguments: [
    "", "2", "2.1", "2.1.", ".1.2", "2.1.358.1", "2.1.358-beta", "v2.1.358", " 2.1.358", "2.1.358\n", "2.1.x", "2..1",
    "2.1.\u{663}", "2.1.3\u{301}", "2.1.12345678901234567", "/2.1/3",
  ])
  func anythingElseIsNone(_ version: String) {
    #expect(!ClaudePlanApproval.isWholeVersion(version))
  }
}
