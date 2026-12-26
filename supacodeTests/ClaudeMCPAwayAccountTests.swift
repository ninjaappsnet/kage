import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// The orders of the second verifier's report: a server only one account has, and unfinished writes in an account
/// whose folder is away.
nonisolated private enum Away {
  static let main = ClaudeMCPBench.main
  static let work = ClaudeMCPBench.work
  static let new = ClaudeMCPBench.new
  static let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  static let two: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]

  /// x stands in one of the two accounts alone, and Kage noted it as gone in the other.
  static func alone(in holder: ClaudeAccountID) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    for _ in 1...2 { try await bench.sync([main, work]) }
    bench.disk.servers[holder == "main" ? "work" : "main"]?["x"] = nil
    for _ in 1...2 { try await bench.sync([main, work]) }
    bench.forgetCommands()
    return bench
  }

  /// x was edited in main, and Kage stopped after it did that many commands of the replacement in Work.
  static func stoppedReplacing(afterCommands count: Int) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    for _ in 1...2 { try await bench.sync([main, work]) }
    bench.disk.servers["main"]?["x"] = two
    return try await stopped(bench.disk, [main, work], afterCommands: count)
  }

  static func stopped(
    _ disk: MadeUpClaudeDisk, _ accounts: [ClaudeAccount], afterCommands count: Int
  ) async throws -> ClaudeMCPBench {
    let whole = ClaudeMCPBench(disk)
    try await whole.sync(accounts)
    let step = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == count })
    return try await stopped(disk, accounts, afterStep: step)
  }

  static func stopped(
    _ disk: MadeUpClaudeDisk, _ accounts: [ClaudeAccount], afterStep step: Int
  ) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(disk, stopAfter: step)
    await #expect(throws: ClaudeMCPBench.Stopped.self) { try await bench.sync(accounts) }
    return ClaudeMCPBench(bench.disk)
  }

  /// x is noted gone in Work, and Kage was stopped around its add to the new account.
  static func stoppedAddingToNew(landed: Bool) async throws -> ClaudeMCPBench {
    let start = try await alone(in: "main")
    let accounts = [main, work, new]
    let whole = ClaudeMCPBench(start.disk)
    try await whole.sync(accounts)
    let add = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    return try await stopped(start.disk, accounts, afterStep: landed ? add : add - 1)
  }
}

nonisolated extension ClaudeMCPBench {
  /// What Kage's file leaves to the next read: a mark of what was seen, without one of what it answers.
  var undecided: [String] {
    (record?.accounts ?? [:]).flatMap { id, entry in
      entry.lastRead.filter { name, mark in
        mark != ClaudeMCPMark.nothing && entry.given[name] == nil && entry.writing[name] == nil
          && entry.refused[name] == nil
      }.map { "\($0.key) in \(id)" }
    }
  }
}

nonisolated extension ClaudeMCPLostServerTests {
  enum Refusal: CaseIterable { case none, byTheTrial, byTheAccount, ofBoth }

  /// The walk checks the same for every order of three events, without refusals.
  @Test(arguments: Refusal.allCases) func onlyALookLeavesAServerToTheNextRead(_ refusal: Refusal) async throws {
    let accounts = [Away.main, Away.work]
    let start = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": Away.one, "z": Away.one]]))
    for _ in 1...2 { try await start.sync(accounts) }
    start.disk.servers["main"]?["x"] = Away.two
    func bench(stopAfter: Int?) -> ClaudeMCPBench {
      let bench = ClaudeMCPBench(start.disk, stopAfter: stopAfter)
      switch refusal {
      case .none: break
      case .byTheTrial: bench.tryWith { $0 == Away.two ? nil : ClaudeStandIn.saved($0) }
      case .byTheAccount: bench.refuse { id, settings in id == "work" && settings == Away.two }
      case .ofBoth: bench.refuse { id, _ in id == "work" }
      }
      return bench
    }
    let whole = bench(stopAfter: nil)
    try await whole.sync(accounts)
    #expect(whole.undecided.isEmpty)
    for step in 1..<whole.steps {
      let stopped = bench(stopAfter: step)
      await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync(accounts) }
      #expect(stopped.undecided.isEmpty, "stopped after step \(step)")
      let next = ClaudeMCPBench(stopped.disk)
      try await next.sync(accounts)
      #expect(next.undecided.isEmpty, "the sync after a stop at step \(step)")
    }
    let moved = ClaudeMCPBench(start.disk)
    moved.beforeWriting(to: "work") { $0.servers["work"] = nil }
    try await moved.sync(accounts)
    #expect(moved.undecided == ["z in work"])
  }

  @Test(arguments: 1...9) func aServerOneAccountHasComesBackWhenItsFolderIsMadeAnewDuringASync(
    step: Int
  ) async throws {
    let before = try await Away.alone(in: "work")
    before.disk.servers["main"]?["z"] = Away.one
    let bench = ClaudeMCPBench(before.disk)
    bench.afterStep(step) { $0.servers["work"] = nil }
    for _ in 1...3 { try await bench.sync([Away.main, Away.work]) }
    #expect(bench.servers(Away.work) == ["x": Away.one, "z": Away.one])
    #expect(bench.servers(Away.main) == ["z": Away.one])
    #expect(bench.commands.filter { $0 == "add x to work" }.count == 1)
    #expect(try bench.lines([Away.main, Away.work]).contains { $0.contains("Kage put x back into Work") })
  }

  /// The person's removal in those seconds comes back once, never twice.
  @Test func aServerRemovedDuringASyncWhereItStoodAloneComesBackOnce() async throws {
    let before = try await Away.alone(in: "work")
    before.disk.servers["main"]?["z"] = Away.one
    let bench = ClaudeMCPBench(before.disk)
    bench.afterStep(5) { $0.servers["work"]?["x"] = nil }
    for _ in 1...2 { try await bench.sync([Away.main, Away.work]) }
    #expect(bench.servers(Away.work)["x"] == Away.one)
    bench.forgetCommands()
    bench.disk.servers["work"]?["x"] = nil
    for _ in 1...3 { try await bench.sync([Away.main, Away.work]) }
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Away.work) == ["z": Away.one])
  }

  enum SecondSync: CaseIterable { case refusesBoth, stopsAfterItsPlan }

  @Test(arguments: SecondSync.allCases) func anOwedServerIsKeptWhileItsAccountIsAway(
    second: SecondSync
  ) async throws {
    let accounts = [Away.main, Away.work]
    var bench = try await Away.stoppedReplacing(afterCommands: 1)
    #expect(bench.servers(Away.work)["x"] == nil)
    switch second {
    case .refusesBoth:
      bench.refuse { id, _ in id == "work" }
      try await bench.sync(accounts)
    case .stopsAfterItsPlan: bench = try await Away.stopped(bench.disk, accounts, afterStep: 3)
    }
    bench = ClaudeMCPBench(bench.disk)
    bench.takeAway(["work"])
    bench.disk.servers["main"] = [:]
    try await bench.sync(accounts)
    #expect(bench.record?.agreed["x"] != nil)
    #expect(try bench.lines(accounts).contains { $0.hasPrefix("Kage couldn't add x to Work yet") })
    bench.takeAway([])
    for _ in 1...2 { try await bench.sync(accounts) }
    #expect(bench.servers(Away.work)["x"] != nil)
    #expect(bench.commands == ["add x to work"])
  }

  /// The price of keeping what a look found: a removal behind such an edit is undone, once.
  @Test func aServerEditedWhileKageWritesItAndThenRemovedComesBackOnce() async throws {
    let accounts = [Away.main, Away.work]
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": Away.one]]))
    for _ in 1...2 { try await bench.sync(accounts) }
    bench.disk.servers["main"]?["x"] = Away.two
    let edited: JSONValue = ["type": "http", "url": "https://e.invalid"]
    bench.beforeWriting(to: "work") { $0.servers["work"]?["x"] = edited }
    try await bench.sync(accounts)
    #expect(bench.servers(Away.work)["x"] == edited)
    bench.forgetCommands()
    bench.disk.servers["work"]?["x"] = nil
    try await bench.sync(accounts)
    #expect(bench.commands == ["add x to work"])
    #expect(bench.servers(Away.work)["x"] == Away.two)
    #expect(try !bench.lines(accounts).contains { $0.contains("put x back") })
    bench.forgetCommands()
    bench.disk.servers["work"]?["x"] = nil
    for _ in 1...3 { try await bench.sync(accounts) }
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Away.work)["x"] == nil)
    #expect(bench.servers(Away.main)["x"] == Away.two)
  }

  /// A person adds x again with other settings while Kage puts it back, and the folder goes once more.
  @Test func whatALookFindsIsKeptWhenTheFolderIsMadeAnewTwice() async throws {
    let start = try await Away.alone(in: "work")
    start.disk.servers["work"] = nil
    let whole = ClaudeMCPBench(start.disk)
    try await whole.sync([Away.main, Away.work])
    for step in 1...whole.steps {
      let bench = ClaudeMCPBench(start.disk)
      bench.afterStep(step) { $0.servers["work"] = ["x": Away.two] }
      try? await bench.sync([Away.main, Away.work])
      bench.disk.servers["work"] = nil
      for _ in 1...2 { try await bench.sync([Away.main, Away.work]) }
      #expect(bench.servers(Away.work)["x"] != nil, "after step \(step)")
      #expect(bench.servers(Away.main)["x"] == nil, "after step \(step)")
    }
  }

  /// formal/claude-mcp-servers/Later.cfg begins in these states. The real sync reaches each of them.
  @Test func theStatesLaterInTheStoryAreReached() async throws {
    let mark = ClaudeMCPMark.of
    for holder in ["main", "work"] {
      let bench = try await Away.alone(in: holder)
      let gone = holder == "main" ? "work" : "main"
      #expect(bench.record?.accounts[holder]?.lastRead["x"] == mark(Away.one))
      #expect(bench.record?.accounts[gone]?.lastRead["x"] == ClaudeMCPMark.nothing)
      #expect(bench.record?.agreed["x"] == Away.one)
      #expect(bench.record?.accounts.values.allSatisfy(\.writing.isEmpty) == true)
    }
    func owes(_ bench: ClaudeMCPBench, last: JSONValue?, began: Bool, landed: Bool) {
      let entry = bench.record?.accounts["work"]
      #expect(entry?.writing["x"]?.goal == mark(Away.two))
      #expect(entry?.writing["x"]?.before == Away.one)
      #expect(entry?.writing["x"]?.addBegan == began)
      #expect(entry?.lastRead["x"] == last.map { mark($0) })
      #expect(bench.servers(Away.work)["x"] == (landed ? Away.two : JSONValue?.none))
      #expect(bench.record?.accounts["main"]?.lastRead["x"] == mark(Away.two))
      #expect(bench.record?.agreed["x"] == Away.two)
    }
    let accounts = [Away.main, Away.work]
    let removed = try await Away.stoppedReplacing(afterCommands: 1)
    owes(removed, last: Away.one, began: true, landed: false)
    owes(try await Away.stoppedReplacing(afterCommands: 2), last: Away.one, began: true, landed: true)
    owes(try await Away.stopped(removed.disk, accounts, afterStep: 3), last: nil, began: false, landed: false)
    owes(try await Away.stopped(removed.disk, accounts, afterCommands: 1), last: nil, began: true, landed: true)
    owes(try await Away.stopped(removed.disk, accounts, afterStep: 6), last: nil, began: true, landed: false)
    let edited = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": Away.one]]))
    for _ in 1...2 { try await edited.sync(accounts) }
    edited.disk.servers["main"]?["x"] = Away.two
    edited.refuse { id, _ in id == "work" }
    try await edited.sync(accounts)
    owes(edited, last: Away.one, began: false, landed: false)
    for landed in [false, true] {
      let bench = try await Away.stoppedAddingToNew(landed: landed)
      #expect(bench.record?.accounts["new"]?.writing["x"]?.addBegan == true)
      #expect(bench.record?.accounts["new"]?.writing["x"]?.before == nil)
      #expect(bench.record?.accounts["new"]?.lastRead["x"] == nil)
      #expect(bench.servers(Away.new)["x"] == (landed ? Away.one : JSONValue?.none))
      #expect(bench.record?.accounts["work"]?.lastRead["x"] == ClaudeMCPMark.nothing)
    }
  }
}

nonisolated extension ClaudeMCPParticipationTests {
  /// Kage was stopped in its add to the new account, whose folder then went.
  @Test func aServerGoneInTwoAccountsStaysGoneThereWhenAnUnseenAddWasAway() async throws {
    let accounts = [Away.main, Away.work, Away.new]
    let bench = try await Away.stoppedAddingToNew(landed: true)
    bench.takeAway(["new"])
    try await bench.sync(accounts)
    bench.disk.servers["main"] = [:]
    try await bench.sync(accounts)
    bench.takeAway([])
    for _ in 1...3 { try await bench.sync(accounts) }
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Away.new)["x"] == Away.one)
    #expect(bench.servers(Away.main).isEmpty)
    #expect(bench.servers(Away.work).isEmpty)
  }

  @Test func aServerAddedAgainAfterItWasGoneEverywhereGoesToAll() async throws {
    let accounts = [Away.main, Away.work]
    let bench = try await Away.alone(in: "main")
    bench.disk.servers["main"]?["x"] = nil
    try await bench.sync(accounts)
    #expect(try bench.lines(accounts).contains { $0.hasPrefix("x is in no account any more") })
    bench.disk.servers["main"]?["x"] = Away.two
    try await bench.sync(accounts)
    #expect(bench.commands == ["add x to work"])
    #expect(bench.servers(Away.work)["x"] == Away.two)
    #expect(try !bench.lines(accounts).contains { $0.hasPrefix("x is in no account any more") })
  }

  /// Kage knows nothing of an account that was away since before its first look.
  @Test func aServerAnAccountKageNeverReadBringsAlongGoesToAll() async throws {
    let accounts = [Away.main, Away.work]
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": Away.one], "work": ["x": Away.one]]))
    bench.takeAway(["work"])
    try await bench.sync(accounts)
    bench.disk.servers["main"] = [:]
    try await bench.sync(accounts)
    #expect(bench.record?.agreed["x"] == nil)
    bench.takeAway([])
    try await bench.sync(accounts)
    #expect(bench.commands == ["add x to main"])
  }

  /// The last holder is away: x isn't forgotten, and stays out of where it was noted gone.
  @Test func aServerWhoseLastAccountIsAwayIsNotForgotten() async throws {
    let accounts = [Away.main, Away.work]
    let bench = try await Away.alone(in: "work")
    bench.takeAway(["work"])
    for _ in 1...2 { try await bench.sync(accounts) }
    #expect(bench.record?.agreed["x"] == Away.one)
    bench.takeAway([])
    for _ in 1...2 { try await bench.sync(accounts) }
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Away.main).isEmpty)
  }
}
