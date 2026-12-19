import Foundation

nonisolated struct ClaudeNamedPath: Codable, Equatable, Hashable, Sendable {
  var text: String
  var path: String
}

nonisolated extension ClaudeConversation {
  static let mostNames = 50
  static let longestNamedPath = 4096

  static func names(in row: Data, at offset: Int64, home: String) -> [String: [ClaudeNamedPath]] { [:] }

  static func names(of found: Found, home: String) -> [ClaudeNamedPath] {
    names(in: found.row, at: found.place.offset, home: home)[entryID(found.place.offset, found.place.block)] ?? []
  }
}
