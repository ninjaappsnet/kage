import CryptoKit
import Foundation
import SupacodeSettingsShared

/// What Kage knows about its syncs, in `~/.config/kage/claude-mcp-servers.json`. A file of its own, because an
/// older Kage drops fields it doesn't know from `claude-accounts.json`.
nonisolated struct ClaudeMCPSyncRecord: Codable, Equatable, Sendable {
  typealias Servers = [String: JSONValue]

  struct Account: Codable, Equatable, Sendable {
    /// The mark of what Kage last saw there, by name. `ClaudeMCPMark.nothing`: it is gone there and stays gone.
    var lastRead: [String: String] = [:]
    /// The mark of the agreed settings that what was last seen answers.
    var given: [String: String] = [:]
    /// What Kage began to write there and hasn't seen finished.
    var writing: [String: Writing] = [:]
    /// The mark of the agreed settings this account can't be given.
    var refused: [String: String] = [:]

    /// Kage saw it only when it looked again during a write, or missed it then. The next read decides: there, it is
    /// an edit; missing, it is owed.
    func isUndecided(_ name: String) -> Bool {
      guard let mark = lastRead[name], mark != ClaudeMCPMark.nothing else { return false }
      return given[name] == nil && writing[name] == nil && refused[name] == nil
    }

    /// A write under way there, or settings refused there, decide by themselves.
    mutating func leaveToTheNextRead(_ name: String, _ mark: String) {
      given[name] = nil
      lastRead[name] = writing[name] == nil && refused[name] == nil ? mark : nil
    }
  }

  struct Writing: Codable, Equatable, Sendable {
    var goal: String
    /// The mark of what Claude Code makes of the goal when it saves it, once a trial told.
    var saved: String?
    /// What Kage took out for it.
    var before: JSONValue?
    /// The mark of what Claude Code makes of those when they go back, tried before Kage took them out.
    var savedBefore: String?
    /// An add began, and Kage hasn't seen yet what stands in the account after it. It may have brought the
    /// `mcpServers` key back in a folder made anew, so a server missing there isn't taken for removed.
    var addBegan = false
  }

  /// A server no account had any more, given again to one whose file or key was missing.
  struct PutBack: Codable, Equatable, Sendable {
    var name: String
    var accountID: ClaudeAccountID
    var date: Date
  }

  /// The last known settings of every server some account has or is owed.
  var agreed: Servers = [:]
  var accounts: [ClaudeAccountID: Account] = [:]
  var putBack: [PutBack] = []
}

/// Compares settings without keeping them. Claude Code adds an empty `args` to what it is given: no difference.
nonisolated enum ClaudeMCPMark {
  static let nothing = ""

  static func of(_ settings: JSONValue?) -> String {
    guard let settings else { return nothing }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = (try? encoder.encode(plain(settings))) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func plain(_ settings: JSONValue) -> JSONValue {
    guard case .object(var fields) = settings, fields["args"] == .array([]) else { return settings }
    fields["args"] = nil
    return .object(fields)
  }
}
