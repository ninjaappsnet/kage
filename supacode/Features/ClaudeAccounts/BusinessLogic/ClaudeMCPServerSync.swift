import Foundation
import SupacodeSettingsShared

/// Copies user-scope MCP servers between the Claude accounts.
///
/// User MCP servers live in each account's `.claude.json` beside its identity, so
/// they can't be shared through a link the way settings are. Instead Kage merges
/// them: a server added or changed in any account goes to all. Kage never decides
/// that one should go: gone in an account, it stays gone there and stays in the others.
///
/// Every account is compared with what Kage last read in that same account (`ClaudeMCPSyncRecord`), never with one
/// common set.
nonisolated enum ClaudeMCPServerSync {
  typealias Servers = [String: JSONValue]
  typealias Record = ClaudeMCPSyncRecord

  struct Account: Equatable, Sendable {
    var id: ClaudeAccountID
    /// Nil when the account's `.claude.json` or its `mcpServers` key is missing.
    var servers: Servers?
  }

  struct Work: Equatable, Sendable {
    var accountID: ClaudeAccountID
    var name: String
    var isPutBack = false
  }

  struct Plan: Equatable, Sendable {
    var record: Record
    var work: [Work] = []
    /// The last settings of the servers no account has any more.
    var gone: Servers = [:]
  }

  /// - Parameter accounts: each account's current servers, highest priority first.
  /// - Parameter awayIDs: accounts whose folder can't be reached now. What Kage knows of them stays as it is.
  static func plan(record: Record, accounts: [Account], awayIDs: Set<ClaudeAccountID> = []) -> Plan {
    let away = record.accounts.filter { awayIDs.contains($0.key) }
    var plan = Plan(record: Record(accounts: away, putBack: record.putBack))
    for account in accounts { plan.record.accounts[account.id] = Record.Account() }
    let names = accounts.reduce(into: Set(record.agreed.keys)) { $0.formUnion(($1.servers ?? [:]).keys) }
    for name in names.sorted() {
      let looks = accounts.map { Look(at: name, in: $0, record) }
      let isHeldAway = away.values.contains { $0.lastRead[name].map { $0 != ClaudeMCPMark.nothing } == true }
      let isOwedAway = away.values.contains { $0.writing[name] != nil }
      guard
        let agreed = agreed(
          on: name, before: record.agreed[name], looks: looks, isKeptAway: isHeldAway || isOwedAway)
      else {
        plan.gone[name] = record.agreed[name]
        continue
      }
      plan.record.agreed[name] = agreed
      let goal = ClaudeMCPMark.of(agreed)
      let isHeld = isHeldAway || looks.contains { $0.settings != nil }
      for look in looks {
        let isNeeded = look.needs(goal)
        plan.record.accounts[look.accountID]?.note(look, name: name, goal: goal, isNeeded: isNeeded)
        guard isNeeded else { continue }
        plan.work.append(
          Work(accountID: look.accountID, name: name, isPutBack: !isHeld && look.wentWithTheKey))
      }
    }
    plan.work.sort { first, second in
      let order = accounts.map(\.id)
      let places = (order.firstIndex(of: first.accountID) ?? 0, order.firstIndex(of: second.accountID) ?? 0)
      return places.0 == places.1 ? first.name < second.name : places.0 < places.1
    }
    return plan
  }

  /// An edit, else what was agreed before, else what an account brings along. Of several, the first account's.
  private static func agreed(on name: String, before: JSONValue?, looks: [Look], isKeptAway: Bool) -> JSONValue? {
    if let edit = looks.first(where: \.isEdit) { return edit.settings }
    let holders = looks.filter { $0.settings != nil }
    guard !holders.isEmpty || isKeptAway || looks.contains(where: \.isOwed) else { return nil }
    let mark = ClaudeMCPMark.of(before)
    if let before, holders.isEmpty || holders.contains(where: { $0.refused != mark }) { return before }
    return holders.first?.settings
  }

  /// One server in one account, against what Kage knows of it there.
  fileprivate struct Look {
    var accountID: ClaudeAccountID
    var settings: JSONValue?
    var mark: String
    var isKnown: Bool
    var lastRead: String?
    var given: String?
    var writing: Record.Writing?
    var refused: String?
    /// Kage was stopped in an add in this account, before it saw what stands there after it.
    var isAfterAnUnseenAdd: Bool
    /// Seen, or missed, only at a look during the sync before.
    var isUndecided: Bool

    init(at name: String, in account: Account, _ record: Record) {
      let known = record.accounts[account.id]
      accountID = account.id
      settings = account.servers?[name]
      mark = ClaudeMCPMark.of(settings)
      isKnown = known != nil && account.servers != nil
      lastRead = known?.lastRead[name]
      given = known?.given[name]
      writing = known?.writing[name]
      refused = known?.refused[name]
      isAfterAnUnseenAdd = known?.writing.values.contains(where: \.addBegan) == true
      isUndecided = known?.isUndecided(name) == true
    }

    private var isOwn: Bool {
      guard let writing else { return false }
      return mark == writing.goal || mark == writing.saved
        || (writing.addBegan && mark == writing.savedBefore)
    }
    var isEdit: Bool { isKnown && settings != nil && (isUndecided || mark != lastRead) && !isOwn }
    var isGone: Bool { isKnown && settings == nil && lastRead != nil && writing == nil && !wentWithTheKey }
    var wentWithTheKey: Bool {
      (!isKnown || isAfterAnUnseenAdd || isUndecided) && settings == nil && writing == nil
        && lastRead != nil && lastRead != ClaudeMCPMark.nothing
    }
    var isOwed: Bool { settings == nil && (writing != nil || wentWithTheKey) }

    func isRefused(_ goal: String) -> Bool { refused == goal && !isEdit }

    func needs(_ goal: String) -> Bool {
      if isGone { return false }
      if writing != nil { return true }
      let isAnswered = isKnown && settings != nil && mark == lastRead && given == goal
      return mark != goal && !isAnswered && !isRefused(goal)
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

nonisolated extension ClaudeMCPSyncRecord.Account {
  fileprivate mutating func note(_ look: ClaudeMCPServerSync.Look, name: String, goal: String, isNeeded: Bool) {
    if look.settings != nil {
      lastRead[name] = look.mark
      if !isNeeded, !look.isRefused(goal) { given[name] = goal }
    } else if look.isGone {
      lastRead[name] = ClaudeMCPMark.nothing
    }
    if look.isRefused(goal) { refused[name] = goal }
    guard isNeeded else { return }
    writing[name] = .init(
      goal: goal, saved: look.writing?.goal == goal ? look.writing?.saved : nil, before: look.writing?.before,
      savedBefore: look.writing?.savedBefore)
  }
}
