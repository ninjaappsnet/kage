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
