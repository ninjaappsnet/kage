import Foundation

/// The subagents under a tab's Claude session, as a paired device is told of them: how many run, and what the ones
/// that run longest do.
nonisolated struct DeviceSubagents: Codable, Equatable, Sendable {
  static let mostDescriptions = 3
  static let longestDescription = 192
  /// What the gate adds to its question to Kage, for a paired device's snapshot and for nothing else.
  static let question = ["subagents": "for-a-paired-device"]

  static func isAsked(for params: [String: String]) -> Bool {
    question.allSatisfy { params[$0] == $1 }
  }

  let count: Int
  /// Longest running first. A subagent without a description is only counted.
  let descriptions: [String]

  init(_ descriptions: [String?]) {
    count = descriptions.count
    self.descriptions = descriptions.compactMap { $0 }.prefix(Self.mostDescriptions).map(Self.cut)
  }

  private static func cut(_ description: String) -> String {
    guard description.utf8.count > longestDescription else { return description }
    let mark = "…"
    var room = longestDescription - mark.utf8.count
    let kept = description.prefix { character in
      room -= character.utf8.count
      return room >= 0
    }
    return kept + mark
  }
}
