import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

nonisolated struct ClaudeMCPParticipationTests {
  private let main = ClaudeMCPBench.main
  private let work = ClaudeMCPBench.work
  private let new = ClaudeMCPBench.new
  private let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true"]
  private let other: JSONValue = ["type": "stdio", "command": "/usr/bin/false"]

  private func synced(_ servers: [String: JSONValue]) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": servers]))
    try await bench.sync([main, work])
    bench.forgetCommands()
    return bench
  }

  private func names(_ bench: ClaudeMCPBench, _ account: ClaudeAccount) -> [String] {
    bench.servers(account).keys.sorted()
  }

  @Test func theFirstAccountAddedWithoutALoginTakesNothingFromMain() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one, "y": other]]))
    try await bench.sync([main])
    try await bench.sync([main, new])
    #expect(names(bench, main) == ["x", "y"])
    #expect(names(bench, new) == ["x", "y"])
    #expect(!bench.commands.contains { $0.hasPrefix("remove") })
  }

  @Test func aNewAccountGivesItsOwnServer() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["new"] = ["y": other]
    try await bench.sync([main, work, new])
    for account in [main, work, new] { #expect(names(bench, account) == ["x", "y"]) }
  }

  @Test func aFolderMadeAnewGetsTheServersAgain() async throws {
    let bench = try await synced(["x": one, "y": other])
    bench.disk.servers["work"] = nil
    try await bench.sync([main, work])
    #expect(names(bench, main) == ["x", "y"])
    #expect(names(bench, work) == ["x", "y"])
  }

  @Test func mainMadeAnewGetsTheServersAgainAlsoWhenItIsAlone() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main])
    bench.disk.servers["main"] = nil
    try await bench.sync([main])
    #expect(names(bench, main) == ["x"])
  }

  @Test func aLogoutChangesNothing() async throws {
    let bench = try await synced(["x": one])
    try await bench.sync([main, work])
    #expect(bench.commands.isEmpty)
  }

  @Test(arguments: ["main", "work"]) func theLastServerRemovedStaysInTheOthersAndGoneThere(_ id: String) async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers[id] = [:]
    try await bench.sync([main, work])
    let stopped = ClaudeMCPBench(bench.disk, stopAfter: 2)
    await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync([main, work]) }
    let after = ClaudeMCPBench(stopped.disk)
    try await after.sync([main, work])
    for account in [main, work] { #expect(names(after, account) == (account.id == id ? [] : ["x"])) }
    #expect((bench.commands + stopped.commands + after.commands).isEmpty)
  }

  @Test func theLastServerRemovedInMainAloneStaysGone() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main])
    bench.disk.servers["main"] = [:]
    for _ in 1...3 { try await bench.sync([main]) }
    #expect(names(bench, main).isEmpty)
    #expect(bench.commands.isEmpty)
  }

  @Test(arguments: [("main", "work"), ("work", "main")])
  func anEditStaysWhereItIsAndTheServerGoneWhereAPersonRemovedIt(_ editing: String, _ removing: String) async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers[editing] = ["x": other]
    bench.disk.servers[removing] = [:]
    for _ in 1...2 { try await bench.sync([main, work]) }
    #expect(bench.disk.servers[editing] == ["x": other])
    #expect(bench.disk.servers[removing] == [:])
    #expect(bench.commands.isEmpty)
  }

  @Test func aServerAddedAgainWhereItWasGoneIsAnEdit() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["work"] = [:]
    try await bench.sync([main, work])
    bench.disk.servers["work"] = ["x": other]
    try await bench.sync([main, work])
    #expect(ClaudeMCPMark.of(bench.servers(main)["x"]) == ClaudeMCPMark.of(other))
    #expect(bench.commands == ["remove x from main", "add x to main"])
  }

  /// A person puts x back in Work at any step after the sync's first look, also where Kage looks right before it
  /// adds z there.
  @Test(arguments: [false, true]) func aServerPutBackWhileKageWritesAnotherWaitsForTheNextSync(
    hasOtherSettings: Bool
  ) async throws {
    let accounts = [main, work, new]
    let start = try await goneInWorkBeforeZIsAdded(accounts)
    let back = hasOtherSettings ? other : try #require(start.disk.servers["main"]?["x"])
    for step in accounts.count...start.steps {
      let bench = ClaudeMCPBench(start.disk)
      bench.afterStep(step) { $0.servers["work"]?["x"] = back }
      try await bench.sync(accounts)
      #expect(bench.commands == ["add z to work", "add z to new"], "put back after step \(step)")
      #expect(bench.servers(work)["x"] == back)
      if step == start.beforeTheLook { #expect(bench.record?.accounts["work"]?.isUndecided("x") == true) }
      bench.forgetCommands()
      try await bench.sync(accounts)
      let replacements = ["remove x from main", "add x to main", "remove x from new", "add x to new"]
      #expect(bench.commands == (hasOtherSettings ? replacements : []), "put back after step \(step)")
      for account in accounts {
        #expect(ClaudeMCPMark.of(bench.servers(account)["x"]) == ClaudeMCPMark.of(back), "after step \(step)")
      }
      bench.forgetCommands()
      try await bench.sync(accounts)
      #expect(bench.commands.isEmpty)
    }
  }

  /// Kage's look finds x there again, and the person removes it once more before the next sync: it comes back once.
  @Test(arguments: [false, true]) func aServerPutBackAtTheLookAndRemovedAgainComesBackOnce(
    hasOtherSettings: Bool
  ) async throws {
    let accounts = [main, work, new]
    let start = try await goneInWorkBeforeZIsAdded(accounts)
    let mains = try #require(start.disk.servers["main"]?["x"])
    let bench = ClaudeMCPBench(start.disk)
    bench.afterStep(start.beforeTheLook) { [other] in $0.servers["work"]?["x"] = hasOtherSettings ? other : mains }
    try await bench.sync(accounts)
    bench.forgetCommands()
    bench.disk.servers["work"]?["x"] = nil
    try await bench.sync(accounts)
    #expect(bench.commands == ["add x to work"])
    #expect(bench.servers(work)["x"] == ClaudeStandIn.saved(mains))
    bench.forgetCommands()
    bench.disk.servers["work"]?["x"] = nil
    for _ in 1...3 { try await bench.sync(accounts) }
    #expect(bench.commands.isEmpty)
    #expect(names(bench, work) == ["z"])
    #expect(names(bench, main) == ["x", "z"])
    #expect(names(bench, new) == ["x", "z"])
  }

  private struct GoneInWork {
    var disk: MadeUpClaudeDisk
    var steps: Int
    var beforeTheLook: Int
  }

  /// x is noted gone in Work. The next sync adds z there and looks at Work right before it does.
  private func goneInWorkBeforeZIsAdded(_ accounts: [ClaudeAccount]) async throws -> GoneInWork {
    let before = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await before.sync(accounts)
    before.disk.servers["work"] = [:]
    try await before.sync(accounts)
    before.disk.servers["main"]?["z"] = one
    let whole = ClaudeMCPBench(before.disk)
    try await whole.sync(accounts)
    let addition = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    return GoneInWork(disk: before.disk, steps: whole.steps, beforeTheLook: addition - 3)
  }

  @Test func anAccountAddedLaterGetsAServerThatIsGoneInAnother() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["work"] = [:]
    try await bench.sync([main, work, new])
    #expect(names(bench, work).isEmpty)
    #expect(names(bench, new) == ["x"])
  }

  @Test func aFolderThatIsMissingAltogetherGetsNoCommandAndLosesNothing() async throws {
    let bench = try await synced(["x": one])
    let servers = bench.servers(work)
    bench.takeAway(["work"])
    bench.disk.servers["work"] = nil
    bench.disk.servers["main"]?["y"] = other
    for _ in 1...2 { try await bench.sync([main, work]) }
    #expect(bench.commands.isEmpty)
    let lines = try bench.lines([main, work])
    #expect(lines.isEmpty)
    bench.takeAway([])
    bench.disk.servers["work"] = servers
    try await bench.sync([main, work])
    #expect(bench.commands == ["add y to work"])
    #expect(names(bench, work) == ["x", "y"])
  }

  @Test func theLastAccountHavingAServerMayBeAwayWithoutTheServerBeingForgotten() async throws {
    let bench = try await synced(["x": one])
    bench.takeAway(["work"])
    bench.disk.servers["main"] = [:]
    try await bench.sync([main, work, new])
    #expect(names(bench, new) == ["x"])
    #expect(bench.removed == nil)
  }

  @Test func ofTwoDifferentEditsMainsWins() async throws {
    let bench = try await synced(["x": one])
    let third: JSONValue = ["type": "http", "url": "https://e.invalid"]
    bench.disk.servers = ["main": ["x": third], "work": ["x": other]]
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": third])
    #expect(bench.servers(work) == ["x": third])
  }

  @Test func nothingIsWrittenAgainForWhatClaudeCodeAddsItself() async throws {
    let bench = try await synced(["x": one])
    #expect(bench.servers(work)["x"] == ["type": "stdio", "command": "/usr/bin/true", "args": []])
    try await bench.sync([main, work])
    #expect(bench.commands.isEmpty)
  }

  @Test func whatAPersonChangesWhileKageWritesElsewhereWaitsForTheNextSync() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["main"] = ["x": other]
    bench.beforeWriting(to: "work") { $0.servers["work"] = ["x": ["type": "http", "url": "https://e.invalid"]] }
    try await bench.sync([main, work])
    #expect(bench.servers(work)["x"] == ["type": "http", "url": "https://e.invalid"])
    try await bench.sync([main, work])
    #expect(bench.servers(main) == bench.servers(work))
    #expect(bench.servers(main)["x"] == ["type": "http", "url": "https://e.invalid"])
  }

  @Test func anAccountThatCantBeReadStopsTheSyncBeforeAnythingIsWritten() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["main"]?["y"] = other
    bench.disk.servers["new"] = [:]
    let record = bench.disk.record
    bench.makeUnreadable("new")
    await #expect(throws: (any Error).self) { try await bench.sync([main, work, new]) }
    #expect(bench.commands.isEmpty)
    #expect(bench.disk.record == record)
    #expect(names(bench, work) == ["x"])
  }

  @Test func whatAPersonDoesAtAnyStepOfASyncReachesEveryAccount() async throws {
    let disk = MadeUpClaudeDisk(servers: ["main": ["x": one, "y": one]])
    for id in ["main", "work"] {
      var step = 1
      while true {
        let bench = ClaudeMCPBench(disk)
        bench.afterStep(step) { [other] disk in
          disk.servers[id, default: [:]]["z"] = other
        }
        try await bench.sync([main, work])
        guard bench.steps >= step else { break }
        try await bench.sync([main, work])
        for account in [main, work] {
          #expect(names(bench, account) == ["x", "y", "z"], "added in \(id) after step \(step)")
        }
        step += 1
      }
      #expect(step > 5)
    }
  }
}
