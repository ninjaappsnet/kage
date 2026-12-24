import Foundation
import SupacodeSettingsShared

/// Everything one sync reads and writes.
nonisolated struct ClaudeMCPSyncPlaces: Sendable {
  typealias Servers = [String: JSONValue]

  /// An account's servers; nil when its `.claude.json` or the key is missing.
  var read: @Sendable (ClaudeAccount) async throws -> Servers?
  var add: @Sendable (ClaudeAccount, String, JSONValue) async throws -> Void
  var remove: @Sendable (ClaudeAccount, String) async throws -> Void
  var record: @Sendable () throws -> ClaudeMCPSyncRecord?
  var saveRecord: @Sendable (ClaudeMCPSyncRecord) throws -> Void
  var removed: @Sendable () throws -> ClaudeMCPRemovedServers
  var saveRemoved: @Sendable (ClaudeMCPRemovedServers) throws -> Void
  /// `mcpServersBaseline`, for an older Kage.
  var syncedSet: @Sendable () -> Servers?
  var saveSyncedSet: @Sendable (Servers?) -> Void
}

/// Copies personal MCP servers between the accounts. It may be stopped after any step: what it is doing is saved
/// before it does it. The order is modelled in formal/claude-mcp-servers.
nonisolated struct ClaudeMCPSync: Sendable {
  typealias Servers = ClaudeMCPServerSync.Servers

  var accounts: [ClaudeAccount]
  var places: ClaudeMCPSyncPlaces
  var now: Date

  func run() async throws {
    try dropExpired()
    let saved = try places.record()
    var seen: [ClaudeMCPServerSync.Account] = []
    for account in accounts {
      seen.append(.init(id: account.id, servers: try await places.read(account)))
    }
    let syncedSet = ClaudeMCPMark.of(set: places.syncedSet())
    let start = saved.flatMap { $0.syncedSets.contains(syncedSet) ? $0 : nil } ?? Self.takeover(saved, seen)
    let plan = ClaudeMCPServerSync.plan(record: start, accounts: seen)
    var record = plan.record
    if !plan.work.isEmpty { record.syncedSets = [syncedSet, ClaudeMCPMark.nothing] }
    if record != saved { try places.saveRecord(record) }
    if !plan.work.isEmpty, places.syncedSet() != nil { places.saveSyncedSet(nil) }

    for work in plan.work {
      guard let account = accounts.first(where: { $0.id == work.accountID }) else { continue }
      try await write(work, to: account, &record)
    }
    try finish(&record)
  }

  /// The first launch with this version, or an older Kage synced in between: nobody counts as having synced.
  private static func takeover(
    _ saved: ClaudeMCPSyncRecord?, _ seen: [ClaudeMCPServerSync.Account]
  ) -> ClaudeMCPSyncRecord {
    var agreed = saved?.agreed ?? [:]
    for account in seen.reversed() { agreed.merge(account.servers ?? [:]) { $1 } }
    return ClaudeMCPSyncRecord(agreed: agreed)
  }

  private func write(
    _ work: ClaudeMCPServerSync.Work, to account: ClaudeAccount, _ record: inout ClaudeMCPSyncRecord
  ) async throws {
    let (name, goal) = (work.name, ClaudeMCPMark.of(work.after))
    if let before = work.before { try keep(before, work, account) }
    record.accounts[account.id]?.writing[name] = goal
    try places.saveRecord(record)

    let current = try await mark(of: name, in: account)
    guard current != goal else { return try settle(name, goal, account, &record) }
    guard current == ClaudeMCPMark.of(work.before) else {
      record.accounts[account.id]?.writing[name] = nil
      if work.after == nil { record.accounts[account.id]?.lastRead[name] = nil }
      return try places.saveRecord(record)
    }

    if work.before != nil { try await remove(name, from: account) }
    if let after = work.after { try await places.add(account, name, after) }
    // Both commands ended well: what stands there now, unless it is nothing, came after them.
    let result = try await mark(of: name, in: account)
    if result == goal || result != ClaudeMCPMark.nothing { try settle(name, goal, account, &record) }
  }

  private func mark(of name: String, in account: ClaudeAccount) async throws -> String {
    ClaudeMCPMark.of(try await places.read(account)?[name])
  }

  private func settle(
    _ name: String, _ goal: String, _ account: ClaudeAccount, _ record: inout ClaudeMCPSyncRecord
  ) throws {
    let isThere = goal != ClaudeMCPMark.nothing
    record.accounts[account.id]?.writing[name] = nil
    record.accounts[account.id]?.lastRead[name] = isThere ? goal : nil
    if isThere {
      record.accounts[account.id]?.synced.insert(name)
    } else {
      record.accounts[account.id]?.synced.remove(name)
    }
    try places.saveRecord(record)
  }

  /// A server that is already gone counts as removed.
  private func remove(_ name: String, from account: ClaudeAccount) async throws {
    do {
      try await places.remove(account, name)
    } catch {
      guard try await places.read(account)?[name] == nil else { throw error }
    }
  }

  private func keep(_ settings: JSONValue, _ work: ClaudeMCPServerSync.Work, _ account: ClaudeAccount) throws {
    var removed = try places.removed()
    removed.keep(settings, of: work.name, in: account, replaced: work.after != nil, on: now)
    try places.saveRemoved(removed)
  }

  private func dropExpired() throws {
    let removed = try places.removed()
    var left = removed
    left.dropExpired(on: now)
    if left != removed { try places.saveRemoved(left) }
  }

  /// An older Kage gets the set to go on from once every account has it, and none while a sync is unfinished.
  private func finish(_ record: inout ClaudeMCPSyncRecord) throws {
    let goal = record.agreed.mapValues { ClaudeMCPMark.of($0) }
    guard record.accounts.values.allSatisfy({ $0.lastRead == goal && $0.writing.isEmpty }) else { return }
    let set = places.syncedSet()
    let marks = [ClaudeMCPMark.of(set: set), ClaudeMCPMark.of(set: record.agreed)]
    guard set != record.agreed || !record.syncedSets.contains(marks[1]) else { return }
    record.syncedSets = marks
    try places.saveRecord(record)
    places.saveSyncedSet(record.agreed)
  }
}
