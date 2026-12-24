import ConcurrencyExtras
import Foundation
import SupacodeSettingsShared

@testable import supacode

nonisolated struct MadeUpClaudeDisk: Hashable, Sendable {
  typealias Servers = [String: JSONValue]

  /// Nil: no `mcpServers` key.
  var servers: [ClaudeAccountID: Servers] = [:]
  var record: Data?
  var removed: Data?
  var syncedSet: Servers?
}

/// A made-up disk and a stand-in for `claude`. Nothing here starts a program or reads a real folder.
nonisolated final class ClaudeMCPBench: Sendable {
  struct Stopped: Error {}
  struct Refused: Error {}

  static let main = ClaudeAccount.main()
  static let work = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/made-up/work")
  static let new = ClaudeAccount(id: "new", name: "New", configDirectoryPath: "/made-up/new")

  private struct State {
    var disk: MadeUpClaudeDisk
    var steps = 0
    var stopAfter: Int?
    var commands: [String] = []
    var changes: [Int: @Sendable (inout MadeUpClaudeDisk) -> Void] = [:]
    var refusesToKeep = false
    var reads: [ClaudeAccountID: Int] = [:]
    var beforeSecondRead: (ClaudeAccountID, @Sendable (inout MadeUpClaudeDisk) -> Void)?
  }

  private let state: LockIsolated<State>

  init(_ disk: MadeUpClaudeDisk = MadeUpClaudeDisk(), stopAfter: Int? = nil) {
    state = LockIsolated(State(disk: disk, stopAfter: stopAfter))
  }

  var disk: MadeUpClaudeDisk {
    get { state.value.disk }
    set { state.withValue { $0.disk = newValue } }
  }
  var commands: [String] { state.value.commands }
  var steps: Int { state.value.steps }

  func afterStep(_ step: Int, _ change: @escaping @Sendable (inout MadeUpClaudeDisk) -> Void) {
    state.withValue { $0.changes[step] = change }
  }

  func refuseToKeep() { state.withValue { $0.refusesToKeep = true } }
  func forgetCommands() { state.withValue { $0.commands = [] } }

  func servers(_ account: ClaudeAccount) -> [String: JSONValue] { disk.servers[account.id] ?? [:] }

  var removed: ClaudeMCPRemovedServers? {
    disk.removed.flatMap { try? JSONDecoder().decode(ClaudeMCPRemovedServers.self, from: $0) }
  }
  var record: ClaudeMCPSyncRecord? {
    disk.record.flatMap { try? JSONDecoder().decode(ClaudeMCPSyncRecord.self, from: $0) }
  }

  func sync(_ accounts: [ClaudeAccount], now: Date = Date(timeIntervalSince1970: 1_800_000_000)) async throws {
    try await ClaudeMCPSync(accounts: accounts, places: places, now: now).run()
  }

  private func step<Value: Sendable>(_ body: @Sendable (inout State) throws -> Value) throws -> Value {
    try state.withValue { state in
      if let stop = state.stopAfter, state.steps >= stop { throw Stopped() }
      let value = try body(&state)
      state.steps += 1
      state.changes[state.steps]?(&state.disk)
      if state.steps == state.stopAfter { throw Stopped() }
      return value
    }
  }

  /// Runs once, when Kage looked at the account a second time or, without that look, at its first write there.
  func beforeWriting(to id: ClaudeAccountID, _ change: @escaping @Sendable (inout MadeUpClaudeDisk) -> Void) {
    state.withValue {
      $0.reads = [:]
      $0.beforeSecondRead = (id, change)
    }
  }

  var placesWhereRemovingFindsNothing: ClaudeMCPSyncPlaces {
    var places = places
    places.remove = { [self] account, name in
      state.withValue { $0.disk.servers[account.id]?[name] = nil }
      throw Refused()
    }
    return places
  }

  var places: ClaudeMCPSyncPlaces {
    ClaudeMCPSyncPlaces(
      read: { [self] account in
        try step { state in
          state.reads[account.id, default: 0] += 1
          if state.reads[account.id] == 2, let (id, change) = state.beforeSecondRead, id == account.id {
            change(&state.disk)
          }
          return state.disk.servers[account.id]
        }
      },
      add: { [self] account, name, settings in
        try step { state in
          state.commands.append("add \(name) to \(account.id)")
          guard state.disk.servers[account.id]?[name] == nil else { throw Refused() }
          state.disk.servers[account.id, default: [:]][name] = Self.asClaudeSavesIt(settings)
        }
      },
      remove: { [self] account, name in
        try step { state in
          state.commands.append("remove \(name) from \(account.id)")
          guard state.disk.servers[account.id]?[name] != nil else { throw Refused() }
          state.disk.servers[account.id]?[name] = nil
        }
      },
      record: { [self] in record },
      saveRecord: { [self] record in try step { $0.disk.record = try Self.encoded(record) } },
      removed: { [self] in removed ?? ClaudeMCPRemovedServers() },
      saveRemoved: { [self] removed in
        try step { state in
          if state.refusesToKeep { throw Refused() }
          state.disk.removed = try Self.encoded(removed)
        }
      },
      syncedSet: { [self] in disk.syncedSet },
      saveSyncedSet: { [self] servers in state.withValue { $0.disk.syncedSet = servers } }
    )
  }

  private static func asClaudeSavesIt(_ settings: JSONValue) -> JSONValue {
    guard case .object(var fields) = settings, fields["type"] == "stdio", fields["args"] == nil else { return settings }
    fields["args"] = []
    return .object(fields)
  }

  private static func encoded(_ value: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
  }
}
