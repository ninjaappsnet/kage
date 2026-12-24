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

  @Test(arguments: ["main", "work"]) func theLastServerRemovedGoesEverywhere(_ id: String) async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers[id] = [:]
    try await bench.sync([main, work])
    #expect(names(bench, main).isEmpty)
    #expect(names(bench, work).isEmpty)
  }

  @Test(arguments: [("main", "work"), ("work", "main")])
  func anEditStaysWhenAnotherAccountRemovedTheServer(_ editing: String, _ removing: String) async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers[editing] = ["x": other]
    bench.disk.servers[removing] = [:]
    try await bench.sync([main, work])
    for account in [main, work] { #expect(ClaudeMCPMark.of(bench.servers(account)["x"]) == ClaudeMCPMark.of(other)) }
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

  @Test func aServerThatIsAlreadyGoneCountsAsRemoved() async throws {
    let bench = try await synced(["x": one])
    bench.disk.servers["main"] = [:]
    let places = bench.placesWhereRemovingFindsNothing
    try await ClaudeMCPSync(accounts: [main, work], places: places, now: .now).run()
    #expect(names(bench, work).isEmpty)
    #expect(bench.record?.agreed.isEmpty == true)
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
