import Foundation

/// What `kage1 requests` and `kage1 answer` carry: one JSON line each way.
nonisolated enum DeviceClaudeRequestsWire {
  static let longestLine = 128 << 10
  /// A list holds at most a few requests, each from an input of at most ``ClaudeQuestions/longestInput``.
  static let longestList = 1 << 20

  nonisolated struct Reply: Codable, Equatable, Sendable {
    var reply: ClaudeAnswerReply
  }

  static func line(_ value: some Encodable) throws -> Data { try JSONEncoder().encode(value) + Data("\n".utf8) }

  static func list(_ line: Data) throws -> ClaudeRequestList {
    try JSONDecoder().decode(ClaudeRequestList.self, from: line)
  }

  static func answer(_ line: Data) throws -> ClaudeRequestAnswer {
    try JSONDecoder().decode(ClaudeRequestAnswer.self, from: line)
  }

  static func reply(_ line: Data) throws -> ClaudeAnswerReply { try JSONDecoder().decode(Reply.self, from: line).reply }
}
