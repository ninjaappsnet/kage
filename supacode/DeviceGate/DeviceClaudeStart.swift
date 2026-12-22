import Foundation

/// Why the Claude of a tab can't take a first message yet, as far as the Mac can tell.
nonisolated struct DeviceClaudeStart: Codable, Equatable, Sendable {
  nonisolated enum Reason: String, Codable, Sendable {
    /// The shell hasn't read the line yet that starts Claude.
    case shellBusy
    /// The shell waits for a command, and no Claude runs.
    case notRunning
    /// Claude asks something that only the person may answer.
    case asks
    /// Claude runs and has written nothing about its state.
    case noStateFile
  }

  var because: Reason?
  /// What Claude said it waits for.
  var words: String?

  init(because: Reason? = nil, words: String? = nil) {
    self.because = because
    self.words = words
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    because = try values.decodeIfPresent(String.self, forKey: .because).flatMap(Reason.init(rawValue:))
    words = try values.decodeIfPresent(String.self, forKey: .words)
  }
}

/// What `kage1 claude-new` prints: what became of the tab with the id it was asked for.
nonisolated struct DeviceClaudeTab: Codable, Equatable, Sendable {
  nonisolated enum Phase: String, Codable, Sendable {
    case open
    /// It was open and is gone. Its id opens no other.
    case closed
  }

  var tab: Phase

  func line() throws -> Data { try JSONEncoder().encode(self) + Data("\n".utf8) }

  static func decode(_ line: Data) throws -> DeviceClaudeTab {
    try JSONDecoder().decode(DeviceClaudeTab.self, from: line)
  }
}
