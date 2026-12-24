import Foundation
import SupacodeSettingsShared

/// Everything one sync reads and writes.
nonisolated struct ClaudeMCPSyncPlaces: Sendable {
  typealias Servers = [String: JSONValue]

  /// False while the account's config folder is missing altogether, such as on a volume that isn't plugged in.
  var isReachable: @Sendable (ClaudeAccount) -> Bool
  /// An account's servers; nil when its `.claude.json` or the key is missing.
  var read: @Sendable (ClaudeAccount) async throws -> Servers?
  /// What Claude Code would save for that account, tried in an empty folder; nil when it refuses the settings.
  var trial: @Sendable (ClaudeAccount, String, JSONValue) async throws -> JSONValue?
  /// False when Claude Code refuses.
  var add: @Sendable (ClaudeAccount, String, JSONValue) async throws -> Bool
  var remove: @Sendable (ClaudeAccount, String) async throws -> Void
  var record: @Sendable () throws -> ClaudeMCPSyncRecord?
  var saveRecord: @Sendable (ClaudeMCPSyncRecord) throws -> Void
  var removed: @Sendable () throws -> ClaudeMCPRemovedServers
  var saveRemoved: @Sendable (ClaudeMCPRemovedServers) throws -> Void
  /// Deletes files that couldn't be read and were moved aside long ago.
  var dropExpiredAside: @Sendable (Date) throws -> Void
  /// `mcpServersBaseline`, the set an older Kage starts from.
  var olderKagesSet: @Sendable () -> Servers?
  var clearOlderKagesSet: @Sendable () async throws -> Void
}

/// Copies personal MCP servers between the accounts. It may be stopped after any step: what it is doing is saved
/// before it does it. The order is modelled in formal/claude-mcp-servers.
nonisolated struct ClaudeMCPSync: Sendable {
  var accounts: [ClaudeAccount]
  var places: ClaudeMCPSyncPlaces
  var now: Date

  func report() throws -> ClaudeMCPSyncReport {
    ClaudeMCPSyncReport(
      record: try places.record() ?? ClaudeMCPSyncRecord(), removed: try places.removed(), accounts: accounts,
      keptIn: ClaudeMCPRemovedServers.shownPath)
  }

  func run() async throws {
    try dropExpired()
    while try await pass() {}
  }

  /// Returns whether a trial refused something new: then other settings may have to go round.
  private func pass() async throws -> Bool {
    let saved = try places.record()
    let away = Set(accounts.filter { !places.isReachable($0) }.map(\.id))
    let present = accounts.filter { !away.contains($0.id) }
    var seen: [ClaudeMCPServerSync.Account] = []
    for account in present { seen.append(.init(id: account.id, servers: try await places.read(account))) }
    let plan = ClaudeMCPServerSync.plan(record: saved ?? ClaudeMCPSyncRecord(), accounts: seen, awayIDs: away)
    let olderKagesSet = places.olderKagesSet()
    try keepWhatIsGone(plan, olderKagesSet)

    var record = plan.record
    record.putBack.removeAll { $0.date.addingTimeInterval(ClaudeMCPRemovedServers.timeKept) <= now }
    if record != saved { try places.saveRecord(record) }
    if olderKagesSet != nil { try await places.clearOlderKagesSet() }

    var isRefusedAnew = false
    for work in plan.work {
      guard let account = present.first(where: { $0.id == work.accountID }) else { continue }
      let observed = seen.first { $0.id == account.id }?.servers?[work.name]
      var writer = Writer(name: work.name, account: account, places: places, now: now, record: record)
      if try await writer.write(over: observed, isPutBack: work.isPutBack) == .refusedByTrial { isRefusedAnew = true }
      record = writer.record
    }
    return isRefusedAnew
  }

  private func keepWhatIsGone(_ plan: ClaudeMCPServerSync.Plan, _ olderKagesSet: [String: JSONValue]?) throws {
    let onlyInItsSet = (olderKagesSet ?? [:]).filter { plan.record.agreed[$0.key] == nil }
    guard !plan.gone.isEmpty || !onlyInItsSet.isEmpty else { return }
    let removed = try places.removed()
    var kept = removed
    for servers in [onlyInItsSet, plan.gone] {
      for (name, settings) in servers.sorted(by: { $0.key < $1.key }) {
        kept.keep(settings, of: name, replacedIn: nil, on: now)
      }
    }
    if kept != removed { try places.saveRemoved(kept) }
  }

  private func dropExpired() throws {
    let removed = try places.removed()
    var left = removed
    left.dropExpired(on: now)
    if left != removed { try places.saveRemoved(left) }
    try places.dropExpiredAside(now)
  }
}

/// Gives one account one server.
nonisolated private struct Writer {
  enum Outcome { case done, refusedByTrial }

  let name: String
  let account: ClaudeAccount
  let places: ClaudeMCPSyncPlaces
  let now: Date
  var record: ClaudeMCPSyncRecord

  private var entry: ClaudeMCPSyncRecord.Account {
    get { record.accounts[account.id] ?? .init() }
    set { record.accounts[account.id] = newValue }
  }

  mutating func write(over observed: JSONValue?, isPutBack: Bool) async throws -> Outcome {
    guard let settings = record.agreed[name] else { return .done }
    let goal = ClaudeMCPMark.of(settings)
    if !isWritten(observed, goal) {
      guard let saved = try await formAfterSaving(settings) else {
        try await refuse(goal)
        return .refusedByTrial
      }
      entry.writing[name]?.saved = saved
    }
    if let observed, !isWritten(observed, goal) {
      guard let saved = try await formAfterSaving(observed) else {
        try await refuse(goal)
        return .refusedByTrial
      }
      entry.writing[name]?.savedBefore = saved
    }

    if let current = try await look() {
      let mark = ClaudeMCPMark.of(current)
      if isWritten(current, goal) {
        try settle(mark, goal)
        return .done
      }
      guard mark == ClaudeMCPMark.of(observed) else {
        try leaveToTheNextRead(mark)
        return .done
      }
      try keep(current)
      entry.writing[name]?.before = current
      try saveThatAnAddBegins()
      try await remove()
    } else {
      try saveThatAnAddBegins()
    }

    if try await places.add(account, name, settings) {
      try await confirm(goal, isPutBack: isPutBack)
    } else {
      try await accountRefused(goal)
    }
    return .done
  }

  private func isWritten(_ settings: JSONValue?, _ goal: String) -> Bool {
    [goal, entry.writing[name]?.saved].contains(ClaudeMCPMark.of(settings))
  }

  /// The mark of what Claude Code makes of the settings, by a trial; nil when it refuses them.
  private func formAfterSaving(_ settings: JSONValue) async throws -> String? {
    guard ClaudeMCPServerName.isAccepted(name) else { return nil }
    return try await places.trial(account, name, settings).map { ClaudeMCPMark.of($0) }
  }

  /// Reads the account again. What was there at the sync's first look and is missing now went in these seconds:
  /// not taken for gone, the next sync adds it again. What was gone and is there again counts as gone no longer.
  /// What is found is written down, because the account's file may be gone at the next read.
  private mutating func look() async throws -> JSONValue? {
    let servers = try await places.read(account)
    for (other, mark) in entry.lastRead where other != name {
      let now = servers?[other]
      guard (now == nil) != (mark == ClaudeMCPMark.nothing) else { continue }
      entry.leaveToTheNextRead(other, now == nil ? mark : ClaudeMCPMark.of(now))
    }
    return servers?[name]
  }

  private mutating func saveThatAnAddBegins() throws {
    entry.writing[name]?.addBegan = true
    try places.saveRecord(record)
  }

  private mutating func saveAsOwed() throws {
    entry.writing[name]?.addBegan = false
    try places.saveRecord(record)
  }

  private mutating func leaveToTheNextRead(_ mark: String) throws {
    entry.writing[name] = nil
    entry.leaveToTheNextRead(name, mark)
    try places.saveRecord(record)
  }

  private mutating func settle(_ mark: String, _ goal: String?) throws {
    entry.writing[name] = nil
    entry.lastRead[name] = mark
    entry.given[name] = goal
    try places.saveRecord(record)
  }

  private mutating func confirm(_ goal: String, isPutBack: Bool) async throws {
    guard let current = try await look() else { return try saveAsOwed() }
    if isPutBack {
      let (server, place) = (name, account.id)
      record.putBack.removeAll { $0.name == server && $0.accountID == place }
      record.putBack.append(.init(name: name, accountID: account.id, date: now))
    }
    let mark = ClaudeMCPMark.of(current)
    guard isWritten(current, goal) else { return try leaveToTheNextRead(mark) }
    try settle(mark, goal)
  }

  /// A trial refused the new settings, or the ones they would replace: nothing is replaced. A server a stopped
  /// replacement took out gets the ones before back.
  private mutating func refuse(_ goal: String) async throws {
    let current = try await look()
    if current == nil, let before = entry.writing[name]?.before {
      try await putBack(before, goal)
    } else {
      entry.refused[name] = goal
      entry.writing[name] = nil
      try places.saveRecord(record)
    }
  }

  /// The account refused what the trial took. Without settings from before, or when it refuses those too, the
  /// server stays owed.
  private mutating func accountRefused(_ goal: String) async throws {
    guard try await look() == nil else { throw ClaudeAccountsError.commandFailed(changedMeanwhile) }
    guard let before = entry.writing[name]?.before else { return try saveAsOwed() }
    try await putBack(before, goal)
  }

  private mutating func putBack(_ before: JSONValue, _ goal: String) async throws {
    try saveThatAnAddBegins()
    guard try await places.add(account, name, before), let current = try await look() else {
      return try saveAsOwed()
    }
    entry.refused[name] = goal
    try settle(ClaudeMCPMark.of(current), nil)
  }

  private var changedMeanwhile: String {
    "The MCP server \(name) changed in \(account.name) while Kage was writing it. The next sync goes on."
  }

  /// A server that is already gone counts as removed.
  private func remove() async throws {
    do {
      try await places.remove(account, name)
    } catch {
      guard try await places.read(account)?[name] == nil else { throw error }
    }
  }

  private func keep(_ settings: JSONValue) throws {
    var removed = try places.removed()
    removed.keep(settings, of: name, replacedIn: account, on: now)
    try places.saveRemoved(removed)
  }
}

/// What `claude mcp` takes as a name. Any other never reaches a command line, where "-x" would be an option.
nonisolated enum ClaudeMCPServerName {
  /// Claude Code keeps "workspace" for itself.
  static func isForACommand(_ name: String) -> Bool { isAccepted(name) && name != "workspace" }

  static func isAccepted(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix("-")
      && name.utf8.allSatisfy { byte in
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
          UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
          true
        default: false
        }
      }
  }
}
