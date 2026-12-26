import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// The orders in which the design before this one lost a server, by the names the verifier gave them.
nonisolated struct ClaudeMCPLostServerTests {
  private let main = ClaudeMCPBench.main
  private let work = ClaudeMCPBench.work
  private let new = ClaudeMCPBench.new
  private let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private let two: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]
  private let three: JSONValue = ["type": "http", "url": "https://e.invalid"]

  private func synced(_ servers: [String: JSONValue], _ accounts: [ClaudeAccount]) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": servers]))
    try await bench.sync(accounts)
    try await bench.sync(accounts)
    bench.forgetCommands()
    return bench
  }

  private func hasX(_ bench: ClaudeMCPBench, _ account: ClaudeAccount) -> Bool { bench.servers(account)["x"] != nil }

  @Test func p1AFolderMadeAnewWhileKageWritesAnotherServerThereGetsEverythingAgain() async throws {
    let before = try await synced(["x": one], [main, work])
    before.disk.servers["main"]?["z"] = two
    var step = 1
    while true {
      let during = ClaudeMCPBench(before.disk)
      during.afterStep(step) { $0.servers["work"] = nil }
      try? await during.sync([main, work])
      guard during.steps >= step else { break }
      let after = ClaudeMCPBench(during.disk)
      try await after.sync([main, work])
      try await after.sync([main, work])
      for account in [main, work] {
        #expect(after.servers(account).keys.sorted() == ["x", "z"], "\(account.id), made anew after step \(step)")
      }
      #expect(!(during.commands + after.commands).contains { $0.hasPrefix("remove") }, "after step \(step)")
      step += 1
    }
    #expect(step > 5)
  }

  /// Kage's own add brings the key back in a folder made anew, and Kage is stopped before it saw what went with it.
  @Test func p1AStopAfterKageWroteIntoAFolderMadeAnewLosesNothing() async throws {
    let before = try await synced(["x": one], [main, work])
    before.disk.servers["main"]?["z"] = two
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync([main, work])
    var stoppedAfterItsAdd = 0
    for anew in 1...whole.steps {
      for stop in anew...(whole.steps + 1) {
        let during = ClaudeMCPBench(before.disk, stopAfter: stop)
        during.afterStep(anew) { $0.servers["work"] = nil }
        try? await during.sync([main, work])
        if during.servers(work).keys.sorted() == ["z"] { stoppedAfterItsAdd += 1 }
        let after = ClaudeMCPBench(during.disk)
        try await after.sync([main, work])
        try await after.sync([main, work])
        let order = "made anew after step \(anew), stopped after step \(stop)"
        for account in [main, work] {
          #expect(after.servers(account).keys.sorted() == ["x", "z"], "\(account.id), \(order)")
        }
        #expect(!(during.commands + after.commands).contains { $0.hasPrefix("remove") }, "\(order)")
      }
    }
    #expect(stoppedAfterItsAdd > 0)
  }

  /// main refuses the edit of work and gets its settings back, saved by Claude Code without a field; Kage is stopped
  /// somewhere, and work is edited again.
  @Test func settingsKagePutBackRightBeforeAStopAreNoEdit() async throws {
    let full: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": [], "disabled": true]
    let before = try await synced(["x": full], [main, work])
    before.disk.servers["work"]?["x"] = two
    let refuses: @Sendable (ClaudeAccountID, JSONValue) -> Bool = { [two] id, settings in
      id == "main" && settings == two
    }
    let whole = ClaudeMCPBench(before.disk)
    whole.refuse(refuses)
    try await whole.sync([main, work])
    #expect(whole.commands == ["remove x from main", "add x to main", "add x to main"])
    for stop in 1...whole.steps {
      let stopped = ClaudeMCPBench(before.disk, stopAfter: stop)
      stopped.refuse(refuses)
      try? await stopped.sync([main, work])
      stopped.disk.servers["work"]?["x"] = three
      let after = ClaudeMCPBench(stopped.disk)
      after.refuse(refuses)
      try await after.sync([main, work])
      try await after.sync([main, work])
      for account in [main, work] {
        #expect(after.servers(account)["x"] == three, "\(account.id), stopped after step \(stop)")
      }
    }
  }

  @Test func aRemovalStaysWhereAnotherServerIsStillOwed() async throws {
    let bench = try await synced(["x": one], [main, work])
    bench.refuse { [two] id, settings in id == "work" && settings == two }
    bench.disk.servers["main"]?["z"] = two
    for _ in 1...2 { try await bench.sync([main, work]) }
    #expect(bench.record?.accounts["work"]?.writing["z"] != nil)
    bench.disk.servers["work"]?["x"] = nil
    for _ in 1...3 { try await bench.sync([main, work]) }
    #expect(!hasX(bench, work))
    #expect(hasX(bench, main))
  }

  /// The server comes back by a late command of Kage's, or by a person with settings of their own.
  @Test(arguments: [false, true]) func aServerNotedGoneThatKageNeverReadThereAgainStaysOutAfterAFolderMadeAnew(
    byAPerson: Bool
  ) async throws {
    let before = try await synced(["x": one], [main, work])
    before.disk.servers["work"]?["x"] = nil
    try await before.sync([main, work])
    before.disk.servers["main"]?["z"] = two
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync([main, work])
    let addition = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    let bench = ClaudeMCPBench(before.disk)
    let back = byAPerson ? three : one
    bench.afterStep(addition - 2) { $0.servers["work"]?["x"] = back }
    bench.afterStep(addition - 1) { $0.servers["work"] = nil }
    for _ in 1...3 { try await bench.sync([main, work]) }
    #expect(bench.commands == ["add z to work"])
    #expect(bench.servers(main) == ["x": one, "z": two])
    #expect(bench.servers(work) == ["z": two])
    let named = try bench.lines([main, work]).filter { $0.hasPrefix("x is missing in Work and stays in the other") }
    #expect(named.count == 1)
    #expect(named.first?.contains("claude mcp add-json --scope user x") == true)
  }

  @Test func aServerNotedGoneThatKageReadsThereAgainComesBackAfterAFolderMadeAnew() async throws {
    let before = try await synced(["x": one], [main, work])
    before.disk.servers["work"]?["x"] = nil
    try await before.sync([main, work])
    before.disk.servers["main"]?["z"] = two
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync([main, work])
    let addition = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    for back in 1...(addition - 3) {
      let bench = ClaudeMCPBench(before.disk)
      bench.afterStep(back) { [one] in $0.servers["work"]?["x"] = one }
      bench.afterStep(addition - 1) { $0.servers["work"] = nil }
      for _ in 1...3 { try await bench.sync([main, work]) }
      #expect(bench.servers(work).keys.sorted() == ["x", "z"], "back after step \(back) of \(whole.steps)")
      #expect(!bench.commands.contains { $0.hasPrefix("remove") })
    }
  }

  @Test func p2AnOlderKageInBetweenThatFindsAnEmptySetLosesNothing() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": [:]], syncedSet: [:]))
    try await bench.sync([main])
    bench.disk.servers["main"] = ["x": one]
    try await bench.sync([main])
    try await bench.sync([main])
    ClaudeMCPOlderKage.sync(&bench.disk, [main, new])
    try await bench.sync([main, new])
    try await bench.sync([main, new])
    #expect(hasX(bench, main))
    #expect(hasX(bench, new))
  }

  @Test(arguments: 0...4) func p3AnOlderKageStoppedInTheMiddleOfItsSyncLosesNothing(_ commands: Int) async throws {
    let bench = try await synced(["x": one], [main, work])
    ClaudeMCPOlderKage.sync(&bench.disk, [main, work, new], stopAfter: commands)
    try await bench.sync([main, work, new])
    try await bench.sync([main, work, new])
    for account in [main, work, new] { #expect(hasX(bench, account), "\(account.id)") }
    #expect(!bench.commands.contains { $0.hasPrefix("remove") })
  }

  @Test func p3WhatAnOlderKageTookOutWithASetOfItsOwnStaysInTheOthers() async throws {
    let bench = try await synced(["x": one], [main, work])
    ClaudeMCPOlderKage.sync(&bench.disk, [main, work])
    ClaudeMCPOlderKage.sync(&bench.disk, [main, work, new], stopAfter: 1)
    #expect(!hasX(bench, main))
    try await bench.sync([main, work, new])
    try await bench.sync([main, work, new])
    #expect(!hasX(bench, main))
    #expect(hasX(bench, work))
    #expect(hasX(bench, new))
    #expect(!bench.commands.contains { $0.hasPrefix("remove") })
  }

  @Test func p4FieldsClaudeCodeDropsAreNoEditAndMainKeepsThem() async throws {
    let full: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": ["a"], "disabled": true]
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": full]]))
    for _ in 1...4 { try await bench.sync([main, work]) }
    #expect(bench.servers(main) == ["x": full])
    #expect(hasX(bench, work))
    #expect(bench.commands == ["add x to work"])
  }

  /// Ended before Kage looks at the account again, the same sync puts the server back; ended later, it is gone there.
  @Test func p5ARemoveThatEndsAfterTheNextLaunchHasReadTakesTheServerFromNoOtherAccount() async throws {
    let before = try await synced(["x": one], [main, work])
    before.disk.servers["main"]?["x"] = two
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync([main, work])
    let removal = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    let stopped = ClaudeMCPBench(before.disk, stopAfter: removal - 1)
    await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync([main, work]) }
    #expect(stopped.commands.isEmpty)
    var (step, inTime, late, named) = (0, 0, 0, 0)
    while true {
      let next = ClaudeMCPBench(stopped.disk)
      if step == 0 { next.disk.servers["work"]?["x"] = nil }
      next.afterStep(step) { $0.servers["work"]?["x"] = nil }
      try await next.sync([main, work])
      guard next.steps >= step else { break }
      if next.commandCount(afterStep: step) < next.commands.count {
        inTime += 1
        #expect(hasX(next, work), "ended after step \(step)")
      } else {
        late += 1
        try await next.sync([main, work])
        let lines = try next.lines([main, work])
        let isNamed = lines.contains { $0.hasPrefix("x is missing in Work and stays in the other accounts.") }
        #expect(isNamed != hasX(next, work), "ended after step \(step)")
        named += isNamed ? 1 : 0
      }
      let after = ClaudeMCPBench(next.disk)
      try await after.sync([main, work])
      #expect(after.commands.allSatisfy { $0.hasSuffix(" work") }, "ended after step \(step)")
      #expect(after.servers(main)["x"] == two, "ended after step \(step)")
      step += 1
    }
    #expect(inTime > 0)
    #expect(late > 0)
    #expect(named > 0)
  }

  @Test func anAddThatEndsAfterTheNextSyncHasReadLosesNoServerAndNoSettings() async throws {
    let before = try await synced(["x": one], [main, work, new])
    before.disk.servers["main"]?["x"] = two
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync([main, work, new])
    let addition = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 2 })
    let stopped = ClaudeMCPBench(before.disk, stopAfter: addition - 1)
    await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync([main, work, new]) }
    #expect(stopped.commands == ["remove x from work"])
    stopped.disk.servers["new"]?["x"] = three
    let next = ClaudeMCPBench(stopped.disk)
    next.afterStep(3) { [two] in $0.servers["work"]?["x"] = two }
    try? await next.sync([main, work, new])
    let after = ClaudeMCPBench(next.disk)
    try await after.sync([main, work, new])
    try await after.sync([main, work, new])
    for account in [main, work, new] { #expect(hasX(after, account), "\(account.id)") }
    let stands = [main, work, new].contains { after.servers($0)["x"] == three }
    #expect(stands || after.removed?.servers.contains { $0.settings == three } == true)
    #expect(!stands)
    let day = Date(timeIntervalSince1970: 1_800_000_000).formatted(date: .long, time: .omitted)
    let lines = try after.lines([main, work, new])
    #expect(lines.contains { $0.hasPrefix("On \(day) Kage replaced the settings of x in ") && $0.contains("New") })
  }
}
