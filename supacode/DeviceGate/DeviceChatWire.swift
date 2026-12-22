import Foundation

/// A path a message of Claude names: as Claude wrote it, and as an absolute path without "." and "..".
nonisolated struct ClaudeNamedPath: Codable, Equatable, Hashable, Sendable {
  var text: String
  var path: String
}

nonisolated struct DeviceChatEntry: Codable, Equatable, Sendable, Identifiable {
  nonisolated enum Kind: Codable, Equatable, Sendable {
    case user(text: String, images: Int)
    case assistant(text: String)
    case step(toolUseID: String, name: String, summary: String)
    case result(toolUseID: String, isError: Bool, isHidden: Bool)
    case compacted
    case problem(text: String)
    case notShown
  }

  var id: String
  var kind: Kind
  var isCut: Bool
  /// What the Mac lets the device open when it asks with this entry; nil when that is nothing, and from an older Mac.
  var names: [ClaudeNamedPath]?
}

nonisolated struct DeviceChatPage: Codable, Equatable, Sendable {
  var conversation: String
  var from: Int64
  var upTo: Int64
  var entries: [DeviceChatEntry]
  /// Tells the row that ends at ``upTo`` from any other; nil in older pages and while the file holds no row.
  var mark: String?
}

/// The last row a device has of a conversation. Where it still stands, so does every row before it.
nonisolated struct DeviceChatLastRow: Hashable, Sendable {
  var conversation: String
  var upTo: Int64
  var mark: String
}

nonisolated struct DeviceChatDetails: Codable, Equatable, Sendable {
  nonisolated enum Line: Codable, Equatable, Sendable {
    case same(String)
    case removed(String)
    case added(String)
  }

  var conversation: String
  var toolUseID: String
  var path: String?
  var input: String
  var diff: [Line]?
  var output: String?
  var isCut: Bool
}

nonisolated enum DeviceChatFrame: Codable, Equatable, Sendable {
  case opened(DeviceChatPage)
  case added(DeviceChatPage)
  case older(DeviceChatPage)
  case details(DeviceChatDetails)
  case unreadable
  case ended
  /// Only for a device that asks with `starting`: no Claude there can take a message yet.
  case starting(DeviceClaudeStart)
}

nonisolated enum DeviceChatAsk: Codable, Equatable, Sendable {
  case older(conversation: String, before: Int64)
  case details(conversation: String, toolUseID: String, stepAt: String, resultAt: String?)
}

nonisolated enum DeviceChatWire {
  static let longestLine = 4 << 20

  static func line(_ frame: DeviceChatFrame) throws -> Data { try JSONEncoder().encode(frame) + Data("\n".utf8) }
  static func line(_ ask: DeviceChatAsk) throws -> Data { try JSONEncoder().encode(ask) + Data("\n".utf8) }
  static func frame(_ line: Data) throws -> DeviceChatFrame {
    try JSONDecoder().decode(DeviceChatFrame.self, from: line)
  }
  static func ask(_ line: Data) throws -> DeviceChatAsk { try JSONDecoder().decode(DeviceChatAsk.self, from: line) }
}
