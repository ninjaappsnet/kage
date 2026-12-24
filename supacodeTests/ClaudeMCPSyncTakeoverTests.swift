import Dependencies
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

nonisolated struct ClaudeMCPSyncTakeoverTests {
  private let main = ClaudeMCPBench.main
  private let work = ClaudeMCPBench.work
  private let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private let other: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]

  @Test func theFirstLaunchWithAnOlderFileRemovesNothing() async throws {
    let bench = ClaudeMCPBench(
      MadeUpClaudeDisk(
        servers: ["main": ["x": one], "work": ["x": other, "y": other]], syncedSet: ["x": one, "y": other, "z": one]))
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": one, "y": other])
    #expect(bench.servers(work) == ["x": one, "y": other])
    #expect(bench.disk.syncedSet == ["x": one, "y": other])
  }

  @Test func whatAnOlderKageRemovedInBetweenComesBack() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one, "y": other]]))
    try await bench.sync([main, work])
    bench.disk.servers = ["main": [:], "work": [:]]
    bench.disk.syncedSet = [:]
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": one, "y": other])
    #expect(bench.servers(work) == ["x": one, "y": other])
  }

  @Test func whatAnOlderKageChangedInBetweenStays() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main, work])
    bench.disk.servers = ["main": ["x": other, "z": one], "work": ["x": other, "z": one]]
    bench.disk.syncedSet = ["x": other, "z": one]
    try await bench.sync([main, work])
    #expect(bench.servers(main) == ["x": other, "z": one])
  }

  @Test func anOlderKageStartsFromNoSetWhileASyncIsUnfinished() async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await bench.sync([main, work])
    bench.disk.servers["main"] = ["x": other]
    let stopped = ClaudeMCPBench(bench.disk, stopAfter: 7)
    await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync([main, work]) }
    #expect(stopped.disk.syncedSet == nil)
    let again = ClaudeMCPBench(stopped.disk)
    try await again.sync([main, work])
    #expect(again.servers(work) == ["x": other])
    #expect(again.disk.syncedSet == ["x": other])
  }

  @Test func aRemovalGoesOnAfterAStop() async throws {
    let first = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": one]]))
    try await first.sync([main, work])
    first.disk.servers["main"] = [:]
    var stop = 1
    while true {
      let stopped = ClaudeMCPBench(first.disk, stopAfter: stop)
      do {
        try await stopped.sync([main, work])
        break
      } catch is ClaudeMCPBench.Stopped {}
      let again = ClaudeMCPBench(stopped.disk)
      try await again.sync([main, work])
      #expect(again.servers(work).isEmpty, "stopped after step \(stop)")
      stop += 1
    }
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

  @Test func aFileThatCannotBeReadIsMovedAsideAndRemovesNothing() throws {
    let storage = SettingsFileStorage.inMemory()
    let url = URL(filePath: "/made-up/claude-mcp-servers.json")
    let broken = Data("{ not json".utf8)
    try storage.save(broken, url)
    try withDependencies {
      $0.claudePrivateFileStorage = storage
      $0.date = .constant(Date(timeIntervalSince1970: 1_800_000_000))
    } operation: {
      let record = try ClaudePrivateFile<ClaudeMCPSyncRecord>(url: url).load()
      #expect(record == nil)
    }
    #expect(try storage.load(URL(filePath: "/made-up/claude-mcp-servers.json.unreadable-1800000000")) == broken)
  }
}
