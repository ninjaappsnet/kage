import Foundation

nonisolated struct ClaudeRequest: Codable, Equatable, Identifiable, Sendable {
  var id: UUID
  var questions: [ClaudeQuestion]
}

nonisolated struct ClaudeWaiting: Codable, Equatable, Sendable {
  nonisolated enum Kind: String, Codable, Sendable {
    case question
    case permission
    case other
  }

  var kind: Kind
  /// Claude Code's own short words, which it cuts; nil when Kage didn't hear them.
  var words: String?
}

nonisolated struct ClaudeRequestList: Codable, Equatable, Sendable {
  var requests: [ClaudeRequest] = []
  var waiting: ClaudeWaiting?
}

nonisolated struct ClaudeRequestAnswer: Codable, Equatable, Sendable {
  var request: UUID
  var tap: UUID
  var choices: [ClaudeChoice]
}

nonisolated enum ClaudeAnswerReply: String, Codable, Sendable {
  /// Handed to the hook that asked. Whether Claude took it, or the Mac was faster, nobody learns.
  case sent
  case other
  case closed
  case refused
}

nonisolated enum ClaudeRequestQuery: String, Sendable {
  case owner = "claude-request-owner"
  case ask = "claude-request"
  case list = "claude-requests"
  case answer = "claude-answer"
}
