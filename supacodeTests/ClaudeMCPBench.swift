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
    var trials: [String] = []
    var away: Set<ClaudeAccountID> = []
    var refuses: @Sendable (ClaudeAccountID, JSONValue) -> Bool = { _, _ in false }
    var tries: @Sendable (JSONValue) throws -> JSONValue? = ClaudeStandIn.saved
    var changes: [Int: @Sendable (inout MadeUpClaudeDisk) -> Void] = [:]
    var refusesToKeep = false
    var unreadable: ClaudeAccountID?
    var commandsBeforeStep: [Int: Int] = [:]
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
  var trials: [String] { state.value.trials }
  var steps: Int { state.value.steps }

  func afterStep(_ step: Int, _ change: @escaping @Sendable (inout MadeUpClaudeDisk) -> Void) {
    state.withValue { $0.changes[step] = change }
  }

  func makeUnreadable(_ id: ClaudeAccountID) { state.withValue { $0.unreadable = id } }
  /// How many commands had run when that many steps were done.
  func commandCount(afterStep step: Int) -> Int { state.value.commandsBeforeStep[step] ?? commands.count }
  /// Their config folders are missing altogether.
  func takeAway(_ ids: Set<ClaudeAccountID>) { state.withValue { $0.away = ids } }
  /// What an account refuses although the trial took it.
  func refuse(_ refuses: @escaping @Sendable (ClaudeAccountID, JSONValue) -> Bool) {
    state.withValue { $0.refuses = refuses }
  }
  /// What a trial answers instead of the stand-in.
  func tryWith(_ tries: @escaping @Sendable (JSONValue) throws -> JSONValue?) { state.withValue { $0.tries = tries } }
  func refuseToKeep() { state.withValue { $0.refusesToKeep = true } }
  func forgetCommands() {
    state.withValue {
      $0.commands = []
      $0.trials = []
    }
  }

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

  func lines(_ accounts: [ClaudeAccount]) throws -> [String] {
    try ClaudeMCPSync(accounts: accounts, places: places, now: .now).report().lines.map(\.text)
  }

  private func step<Value: Sendable>(_ body: @Sendable (inout State) throws -> Value) throws -> Value {
    try state.withValue { state in
      if let stop = state.stopAfter, state.steps >= stop { throw Stopped() }
      state.commandsBeforeStep[state.steps] = state.commands.count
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
      isReachable: { [self] account in !state.value.away.contains(account.id) },
      read: { [self] account in
        try step { state in
          if state.unreadable == account.id { throw Refused() }
          state.reads[account.id, default: 0] += 1
          if state.reads[account.id] == 2, let (id, change) = state.beforeSecondRead, id == account.id {
            change(&state.disk)
          }
          return state.disk.servers[account.id]
        }
      },
      trial: { [self] account, name, settings in
        try step { state in
          state.trials.append("\(name) for \(account.id)")
          return try state.tries(settings)
        }
      },
      add: { [self] account, name, settings in
        try step { state in
          state.commands.append("add \(name) to \(account.id)")
          guard state.disk.servers[account.id]?[name] == nil, !state.refuses(account.id, settings),
            let saved = ClaudeStandIn.saved(settings)
          else { return false }
          state.disk.servers[account.id, default: [:]][name] = saved
          return true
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
      dropExpiredAside: { _ in },
      olderKagesSet: { [self] in disk.syncedSet },
      clearOlderKagesSet: { [self] in try step { $0.disk.syncedSet = nil } }
    )
  }

  private static func encoded(_ value: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
  }
}
