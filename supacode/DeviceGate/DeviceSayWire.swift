import Foundation

nonisolated struct DeviceSayMessage: Codable, Equatable, Sendable {
  var id: UUID
  var conversation: String
  var text: String

  var sessionID: String { String(conversation.prefix { $0 != ":" }) }
}

nonisolated enum DeviceSayObstacle: String, Codable, Equatable, Sendable {
  case waiting
  case notRunning
  /// Claude hasn't said what it is doing, as before a folder is trusted.
  case notReady
  case otherConversation
  case toolsKeepComing
  case outOfTime
  case anotherMessage
  case empty
  case command
  case tooLong
}

nonisolated enum DeviceSayOutcome: Codable, Equatable, Sendable {
  case typedAndReturned
  case notTyped(DeviceSayObstacle)
  case standsInPrompt(DeviceSayObstacle)
}

nonisolated enum DeviceSayFrame: Codable, Equatable, Sendable {
  case opened
  case answered(id: UUID, outcome: DeviceSayOutcome)
}

nonisolated enum DeviceSayWire {
  static let longestLine = 1 << 20

  static func line(_ message: DeviceSayMessage) throws -> Data { try JSONEncoder().encode(message) + Data("\n".utf8) }
  static func line(_ frame: DeviceSayFrame) throws -> Data { try JSONEncoder().encode(frame) + Data("\n".utf8) }
  static func message(_ line: Data) throws -> DeviceSayMessage {
    try JSONDecoder().decode(DeviceSayMessage.self, from: line)
  }
  static func frame(_ line: Data) throws -> DeviceSayFrame { try JSONDecoder().decode(DeviceSayFrame.self, from: line) }
}
