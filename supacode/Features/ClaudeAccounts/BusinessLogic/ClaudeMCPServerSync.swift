import Foundation
import SupacodeSettingsShared

/// Keeps user-scope MCP servers identical across every Claude account.
///
/// User MCP servers live in each account's `.claude.json` beside its identity, so
/// they can't be shared through a link the way settings are. Instead Kage merges
/// them: a server added, changed or removed in any account propagates to all.
///
/// Every account is compared with what Kage last read in that same account (`ClaudeMCPSyncRecord`), never with one
/// common set: only so a server a new account doesn't have yet differs from one a person removed.
nonisolated enum ClaudeMCPServerSync {
  typealias Servers = [String: JSONValue]

  struct Account: Equatable, Sendable {
    var id: ClaudeAccountID
    /// Nil when the account's `.claude.json` or its `mcpServers` key is missing.
    var servers: Servers?
  }

  struct Work: Equatable, Sendable {
    var accountID: ClaudeAccountID
    var name: String
    var before: JSONValue?
    var after: JSONValue?
  }

  struct Plan: Equatable, Sendable {
    var record: ClaudeMCPSyncRecord
    var work: [Work]
  }

  /// - Parameter accounts: each account's current servers, highest priority first.
  static func plan(record: ClaudeMCPSyncRecord, accounts: [Account]) -> Plan {
    let names = accounts.reduce(into: Set(record.agreed.keys)) { $0.formUnion(($1.servers ?? [:]).keys) }
      .union(record.accounts.values.flatMap(\.lastRead.keys)).sorted()
    var next = ClaudeMCPSyncRecord(syncedSets: record.syncedSets)
    for name in names {
      next.agreed[name] = agreed(on: name, record: record, looks: accounts.map { Look(at: name, in: $0, record) })
    }
    var work: [Work] = []
    for account in accounts {
      let servers = account.servers ?? [:]
      let known = account.servers == nil ? nil : record.accounts[account.id]
      var entry = ClaudeMCPSyncRecord.Account(lastRead: servers.mapValues { ClaudeMCPMark.of($0) })
      for name in names {
        let (before, after) = (servers[name], next.agreed[name])
        if ClaudeMCPMark.of(before) == ClaudeMCPMark.of(after) {
          if after != nil { entry.synced.insert(name) }
        } else {
          if known?.synced.contains(name) == true { entry.synced.insert(name) }
          work.append(Work(accountID: account.id, name: name, before: before, after: after))
        }
      }
      next.accounts[account.id] = entry
    }
    return Plan(record: next, work: work)
  }

  /// What every account is to have: an edit, else nothing when a person removed it, else what was agreed before,
  /// else what an account brings along. Of several, the first account's.
  private static func agreed(on name: String, record: ClaudeMCPSyncRecord, looks: [Look]) -> JSONValue? {
    if let edit = looks.first(where: \.isEdit) { return edit.settings }
    if looks.contains(where: \.isRemoval) { return nil }
    if let agreed = record.agreed[name] { return agreed }
    let isRemovalUnfinished = looks.contains { $0.lastRead.map { $0 != ClaudeMCPMark.nothing } == true }
    return isRemovalUnfinished ? nil : looks.lazy.compactMap(\.settings).first
  }

  /// One server in one account, against what Kage last read there.
  private struct Look {
    var settings: JSONValue?
    /// Nil when Kage knows nothing about the account: it is new, or its folder was made anew.
    var lastRead: String?
    var wasSynced = false
    /// What Kage was writing there when it was stopped.
    var writing: String?

    init(at name: String, in account: Account, _ record: ClaudeMCPSyncRecord) {
      settings = account.servers?[name]
      guard account.servers != nil, let known = record.accounts[account.id] else { return }
      lastRead = known.lastRead[name] ?? ClaudeMCPMark.nothing
      wasSynced = known.synced.contains(name)
      writing = known.writing[name]
    }

    var isEdit: Bool {
      guard let settings, let lastRead else { return false }
      let mark = ClaudeMCPMark.of(settings)
      return mark != lastRead && mark != writing
    }

    var isRemoval: Bool {
      settings == nil && wasSynced && writing == nil && lastRead != nil && lastRead != ClaudeMCPMark.nothing
    }
  }

  /// The `mcpServers` object of a `.claude.json`, or nil when the file or key is
  /// missing. Throws only for a file that exists but isn't JSON, so a sync never
  /// mistakes an unreadable file for "every server was removed".
  static func readServers(globalStateURL: URL) throws -> Servers? {
    guard FileManager.default.fileExists(atPath: globalStateURL.path(percentEncoded: false)) else { return nil }
    let data = try Data(contentsOf: globalStateURL)
    let root = try JSONDecoder().decode(JSONValue.self, from: data)
    return root.objectValue?["mcpServers"]?.objectValue
  }

  /// Compact JSON for `claude mcp add-json`.
  static func encodedConfiguration(_ value: JSONValue) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(bytes: try encoder.encode(value), encoding: .utf8) ?? "{}"
  }
}
