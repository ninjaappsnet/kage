import Foundation

/// A question of Claude that waits for an answer. Kage's hook makes the id, so no id is ever given twice.
nonisolated struct ClaudeRequest: Codable, Equatable, Identifiable, Sendable {
  var id: UUID
  var questions: [ClaudeQuestion]
}

/// What Claude waits for when nothing but the terminal can answer it.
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

/// Everything that is open in a tab. What isn't in it is closed.
nonisolated struct ClaudeRequestList: Codable, Equatable, Sendable {
  var requests: [ClaudeRequest] = []
  var waiting: ClaudeWaiting?
}

/// What a person sent with one tap. Sent again after a broken connection it keeps its tap.
nonisolated struct ClaudeRequestAnswer: Codable, Equatable, Sendable {
  var request: UUID
  var tap: UUID
  var choices: [ClaudeChoice]
}

nonisolated enum ClaudeAnswerReply: String, Codable, Sendable {
  /// Handed to the hook that asked. Whether Claude took it, or the Mac was faster, nobody learns.
  case sent
  /// Another tap was handed over before.
  case other
  /// No such request is open.
  case closed
  /// The choices don't fit the questions; the request stays open.
  case refused
}

/// What Kage's hook and the gate ask the running Kage.
nonisolated enum ClaudeRequestQuery: String, Sendable {
  case owner = "claude-request-owner"
  case ask = "claude-request"
  case list = "claude-requests"
  case answer = "claude-answer"
}
