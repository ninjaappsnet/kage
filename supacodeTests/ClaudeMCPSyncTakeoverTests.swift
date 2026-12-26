import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

nonisolated struct ClaudeMCPSyncTakeoverTests {
  private let main = ClaudeMCPBench.main
  private let work = ClaudeMCPBench.work
  private let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private let other: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]

  @Test func theFirstLaunchWithAnOlderFileRemovesNothingAndKeepsWhatOnlyTheSetHolds() async throws {
    let bench = ClaudeMCPBench(
      MadeUpClaudeDisk(
        servers: ["main": ["x": one], "work": ["x": other, "y": other]], syncedSet: ["x": one, "y": other, "z": one]))
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": one, "y": other])
    #expect(bench.servers(work) == ["x": one, "y": other])
    #expect(bench.disk.syncedSet == nil)
    #expect(bench.removed?.servers.map(\.name).sorted() == ["x", "z"])
    #expect(bench.removed?.servers.first { $0.name == "z" }?.settings == one)
    #expect(bench.removed?.servers.first { $0.name == "z" }?.places.map(\.accountID) == [nil])
    #expect(try bench.lines([main, work]).contains { $0.hasPrefix("z is in no account any more.") })
  }

  @Test func theSetIsClearedOnDiskBeforeTheFirstCommand() async throws {
    let disk = MadeUpClaudeDisk(servers: ["main": ["x": one], "work": ["y": other]], syncedSet: ["x": one, "z": one])
    var stop = 1
    while true {
      let bench = ClaudeMCPBench(disk, stopAfter: stop)
      do {
        try await bench.sync([main, work])
        break
      } catch is ClaudeMCPBench.Stopped {}
      if !bench.commands.isEmpty { #expect(bench.disk.syncedSet == nil, "stopped after step \(stop)") }
      if bench.disk.syncedSet == nil { #expect(bench.removed?.servers.map(\.name) == ["z"], "after step \(stop)") }
      stop += 1
    }
    #expect(stop > 5)
  }

  @MainActor @Test(.dependencies) func theSetIsGoneFromTheFileItselfAtTheFirstCommand() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "claude-accounts.json")
    let servers = ["main": ["x": one], "work": [:]]
    let atTheFirstCommand = LockIsolated<Data?>(nil)
    var client = ClaudeAccountsClient.testValue
    client.readMCPServers = { servers[$0.id] }
    client.addMCPServer = { _, _, _ in
      let data = try Data(contentsOf: url)
      atTheFirstCommand.withValue { $0 = $0 ?? data }
      return false
    }
    try await withDependencies {
      $0.claudePrivateFileStorage = ClaudePrivateFileStorageKey.liveValue
    } operation: { [client] in
      @Shared(ClaudeAccountsFileKey(url: url)) var file = ClaudeAccountsFile()
      $file.withLock { $0.mcpServersBaseline = ["x": one] }
      #expect(try String(contentsOf: url, encoding: .utf8).contains("mcpServersBaseline"))
      let live = ClaudeMCPSyncPlaces(client: client, file: $file)
      var places = ClaudeMCPBench(MadeUpClaudeDisk(servers: servers)).places
      places.olderKagesSet = live.olderKagesSet
      places.clearOlderKagesSet = live.clearOlderKagesSet
      places.add = live.add
      try await ClaudeMCPSync(accounts: [main, work], places: places, now: .now).run()
    }
    let data = try #require(atTheFirstCommand.value)
    let text = try #require(String(bytes: data, encoding: .utf8))
    #expect(!text.contains("mcpServersBaseline"))
  }

  @Test func whatAnOlderKageRemovedEverywhereIsKeptAndNamed() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one, "y": other]]))
    try await bench.sync([main, work])
    bench.disk.servers = ["main": [:], "work": [:]]
    bench.disk.syncedSet = [:]
    try await bench.sync([main, work])
    #expect(bench.servers(main).isEmpty)
    #expect(bench.removed?.servers.map(\.name) == ["x", "y"])
    #expect(bench.record?.agreed.isEmpty == true)
    #expect(try bench.lines([main, work]).first?.hasPrefix("x and y are in no account any more.") == true)
  }

  @Test func theNextSyncOfAnOlderKagePlansNoRemoval() async throws {
    let bench = ClaudeMCPBench(
      MadeUpClaudeDisk(servers: ["main": ["x": one], "work": ["y": other]], syncedSet: ["x": one, "y": other]))
    try await bench.sync([main, work])
    let file = bench.disk
    let plan = ClaudeMCPOlderKage.plan(
      baseline: file.syncedSet, accounts: ["main", "work", "new"].map { ($0, file.servers[$0] ?? [:]) })
    #expect(plan.operations.values.joined().allSatisfy { $0.kind != .remove })
    #expect(plan.merged.keys.sorted() == ["x", "y"])
  }

  @Test func whatAnOlderKageChangedInBetweenStays() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main, work])
    bench.disk.servers = ["main": ["x": other, "z": one], "work": ["x": other, "z": one]]
    bench.disk.syncedSet = ["x": other, "z": one]
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": other, "z": one])
  }

  @Test func withoutKagesFileTheLaunchCountsAsTheFirst() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main, work])
    bench.disk.record = nil
    bench.disk.servers["work"] = [:]
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": one])
    #expect(bench.servers(work) == ["x": one])
  }
}
