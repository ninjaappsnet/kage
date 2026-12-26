import Foundation
import SupacodeSettingsShared

@testable import supacode

/// The merge of Kage 2.7.0 as it was released (ClaudeMCPServerSync.plan at v2.7.0) over the made-up disk.
nonisolated enum ClaudeMCPOlderKage {
  typealias Servers = [String: JSONValue]

  /// Returns whether it finished; it stops before the command after that many.
  @discardableResult
  static func sync(_ disk: inout MadeUpClaudeDisk, _ accounts: [ClaudeAccount], stopAfter: Int = .max) -> Bool {
    let plan = plan(baseline: disk.syncedSet, accounts: accounts.map { ($0.id, disk.servers[$0.id] ?? [:]) })
    var commandsLeft = stopAfter
    func runs() -> Bool {
      commandsLeft -= 1
      return commandsLeft >= 0
    }
    for account in accounts {
      for operation in plan.operations[account.id] ?? [] {
        if disk.servers[account.id]?[operation.serverName] != nil {
          guard runs() else { return false }
          disk.servers[account.id]?[operation.serverName] = nil
        }
        if case .upsert(let settings) = operation.kind {
          guard runs() else { return false }
          disk.servers[account.id, default: [:]][operation.serverName] = ClaudeStandIn.saved(settings)
        }
      }
    }
    disk.syncedSet = plan.merged
    return true
  }

  struct Operation: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
      case upsert(JSONValue)
      case remove
    }

    var serverName: String
    var kind: Kind
  }

  struct Plan: Equatable, Sendable {
    /// The agreed set every account ends up with, and the next baseline.
    var merged: Servers
    /// Per account, in the order given, the edits that bring it to `merged`.
    var operations: [ClaudeAccountID: [Operation]]

    var isNoOp: Bool { operations.values.allSatisfy(\.isEmpty) }
  }

  /// - Parameter accounts: each account's current servers, highest priority first.
  static func plan(
    baseline: Servers?,
    accounts: [(id: ClaudeAccountID, servers: Servers)]
  ) -> Plan {
    var names = Set(baseline.map { Array($0.keys) } ?? [])
    for account in accounts { names.formUnion(account.servers.keys) }

    var merged: Servers = [:]
    for name in names {
      let value: JSONValue?
      if let baseline {
        let original = baseline[name]
        let change = accounts.first { $0.servers[name] != original }
        value = change.map { $0.servers[name] } ?? original
      } else {
        value = accounts.lazy.compactMap { $0.servers[name] }.first
      }
      if let value { merged[name] = value }
    }

    var operations: [ClaudeAccountID: [Operation]] = [:]
    for account in accounts {
      var edits: [Operation] = []
      for name in names.sorted() {
        let current = account.servers[name]
        let target = merged[name]
        guard current != target else { continue }
        if let target {
          edits.append(Operation(serverName: name, kind: .upsert(target)))
        } else {
          edits.append(Operation(serverName: name, kind: .remove))
        }
      }
      operations[account.id] = edits
    }
    return Plan(merged: merged, operations: operations)
  }
}
