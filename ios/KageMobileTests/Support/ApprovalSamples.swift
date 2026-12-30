import Foundation

@testable import KageMobileKit

/// Made-up plans a device may approve, or not.
extension PlanSamples {
  static func approvable(
    _ mode: ClaudeModeAfterPlan = .auto, _ number: Int = 1, _ text: String = tidy
  ) -> ClaudeRequest {
    request(number, text, approval: .offered(mode))
  }

  static func request(_ number: Int, _ text: String = tidy, approval: ClaudePlanApproval?) -> ClaudeRequest {
    ClaudeRequest(id: AnswerSamples.request(number).id, plan: ClaudePlan(text: text, approval: approval))
  }
}

extension MacSnapshot {
  /// A Mac whose Kage also tells whether a plan can be approved.
  static func withApprovals(_ activity: Activity = .idle) -> MacSnapshot {
    var snapshot = withPlans(activity)
    snapshot.listsPlanApprovals = true
    return snapshot
  }
}

extension ChatAnswerPhone {
  static func arrivedWithApprovals(ends: LateEnds? = nil) async throws -> ChatAnswerPhone {
    try await arrived(listsPlans: true, listsApprovals: true, ends: ends)
  }

  /// The plan was read to its end: its card and the button below its last line have been in sight long enough.
  static func read(_ request: ClaudeRequest = PlanSamples.approvable()) async throws -> ChatAnswerPhone {
    let phone = try await arrivedWithApprovals()
    await phone.list([request])
    await phone.settleWhole()
    return phone
  }

  func tapApprove(_ mode: ClaudeModeAfterPlan = .auto) async {
    await send(.approveTapped(.init(mode: mode)))
    await chat.acceptTyping()
  }

  func tapSendAgain() async throws {
    guard let id = answers.taps.last?.id else { return }
    await send(.sendAgainTapped(id))
    await chat.acceptTyping()
  }

  func wait(_ duration: Duration) async { await phone.waitForConnections(duration) }

  /// The modes the app sent approvals with, nil for any other answer.
  var approvals: [ClaudeModeAfterPlan?] { sent.map(\.mode) }
}
