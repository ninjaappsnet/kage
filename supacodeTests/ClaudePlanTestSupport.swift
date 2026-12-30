import Foundation
import Testing

@testable import supacode

nonisolated enum ClaudePlanSamples {
  static let words = "approve plan"
  static let text = "# Tidy up\n\n1. Read the file\n2. Take the *second* step out\n"
  static let place = "/Users/someone/.claude/plans/made-up.md"
  static let sentBack = ClaudeDecision.deny(words: "Leave the second step out.")

  static var plan: ClaudePlan { ClaudePlan(text: text) }

  static func input(_ text: String = text, place: String = place, more: [String: Any?] = [:]) throws -> Data {
    let known: [String: Any?] = ["plan": text, "planFilePath": place]
    return try JSONSerialization.data(withJSONObject: known.merging(more) { $1 }.compactMapValues(\.self))
  }

  static func message(_ input: Data, changing changes: [String: Any?] = [:]) throws -> Data {
    let known: [String: Any?] = ["tool_name": "ExitPlanMode", "permission_mode": "plan", "prompt_id": "made-up"]
    return try ClaudeHookBench.hookInput(input, changing: known.merging(changes) { $1 })
  }

  /// A text of one line that makes the hook's question to Kage exactly as long.
  static func text(asking bytes: Int, with more: [String: String] = [:]) throws -> String {
    let query = [
      "query": "claude-request", "surfaceID": ClaudeQuestionSamples.tab.uuidString, "id": UUID().uuidString,
      "tool": "ExitPlanMode", "plan": "",
    ]
    let rest = try JSONSerialization.data(withJSONObject: query.merging(more) { $1 }).count
    let most = 32 << 10
    let doubled = bytes - rest - most
    return String(repeating: "\"", count: doubled) + String(repeating: "x", count: most - doubled)
  }
}

@MainActor
extension ClaudeRequests {
  func ask(plan: ClaudePlan = ClaudePlanSamples.plan, from hook: FakeHookConnection) throws -> UUID {
    let id = UUID()
    try #require(ask(id: id, tab: ClaudeQuestionSamples.tab, plan: plan, from: hook.connection))
    return id
  }
}
