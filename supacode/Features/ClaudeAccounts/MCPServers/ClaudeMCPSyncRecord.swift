import CryptoKit
import Foundation
import SupacodeSettingsShared

/// What Kage knows about its syncs, in `~/.config/kage/claude-mcp-servers.json`. A file of its own, because an
/// older Kage drops fields it doesn't know from `claude-accounts.json`.
nonisolated struct ClaudeMCPSyncRecord: Codable, Equatable, Sendable {
  typealias Servers = [String: JSONValue]

  struct Account: Codable, Equatable, Hashable, Sendable {
    /// The names Kage last read there, each with the mark of its settings.
    var lastRead: [String: String] = [:]
    /// The names it had when it last finished a sync.
    var synced: Set<String> = []
    /// What Kage is writing there; an empty mark is a removal.
    var writing: [String: String] = [:]
  }

  /// The set every account is to end up with, saved before anything is written.
  var agreed: Servers = [:]
  var accounts: [ClaudeAccountID: Account] = [:]
  /// Marks `mcpServersBaseline` may have unless an older Kage synced in between.
  var syncedSets: [String] = []
}

/// Compares settings without keeping them. Claude Code adds an empty `args` to what it is given: no difference.
nonisolated enum ClaudeMCPMark {
  static let nothing = ""

  static func of(_ settings: JSONValue?) -> String {
    guard let settings else { return nothing }
    return hash(plain(settings))
  }

  static func of(set servers: [String: JSONValue]?) -> String {
    guard let servers else { return nothing }
    return hash(.object(servers.mapValues(plain)))
  }

  private static func plain(_ settings: JSONValue) -> JSONValue {
    guard case .object(var fields) = settings, fields["args"] == .array([]) else { return settings }
    fields["args"] = nil
    return .object(fields)
  }

  private static func hash(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = (try? encoder.encode(value)) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
