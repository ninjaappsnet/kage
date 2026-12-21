import Foundation

nonisolated struct DeviceSayMessage: Codable, Equatable, Sendable {
  var id: UUID
  var conversation: String
  var text: String

  var sessionID: String { String(conversation.prefix { $0 != ":" }) }
}

nonisolated enum DeviceSayObstacle: String, Error, Codable, Equatable, Sendable {
  case waiting
  case notRunning
  /// Claude hasn't said what it is doing, as before a folder is trusted.
  case notReady
  case otherConversation
  case toolsKeepComing
  case outOfTime
  case anotherMessage
  /// The screen doesn't show Claude's prompt as Kage knows it.
  case promptUnreadable
  /// One stands in the prompt and one is set aside. Claude keeps only one of them when another text comes.
  case twoDrafts
  case promptDiffers
  /// Only white space stands in the prompt, and Ctrl+S can't set that aside.
  case whiteSpace
  /// The Mac can't read or keep which mark was typed last, so a new screen couldn't be told from an old one.
  case markUnknown
  case empty
  case command
  case tooLong
}

nonisolated enum DeviceSayOutcome: Codable, Equatable, Sendable {
  case typedAndReturned
  case notTyped(DeviceSayObstacle)
  /// No word was typed, but the keys that clear the prompt were: a mark may stand in it and a draft may be set aside.
  case keysOnly(DeviceSayObstacle)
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
