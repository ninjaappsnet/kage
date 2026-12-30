import Foundation

extension ClaudePlanApproval {
  /// The mode Claude would go on in, where the Mac lets this device approve the plan.
  var mode: ClaudeModeAfterPlan? {
    if case .offered(let mode) = self { mode } else { nil }
  }
}

extension ClaudeRequest {
  /// The same plan, with what the Mac says now about approving it.
  func saying(_ approval: ClaudePlanApproval?) -> ClaudeRequest {
    guard var plan else { return self }
    plan.approval = approval
    return ClaudeRequest(id: id, plan: plan)
  }
}

extension ClaudeRequestList {
  /// Without what a Mac says about approving plans although the app didn't ask.
  var withoutApprovals: ClaudeRequestList {
    var list = self
    list.requests = requests.map { $0.saying(nil) }
    return list
  }
}
