import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Walks the real sync through every order of three events over made-up accounts with two servers, with a stop after
/// every single step. Mirrors formal/claude-mcp-servers/Servers.tla.
nonisolated struct ClaudeMCPSyncWalkTests {
  @Test(.timeLimit(.minutes(20))) func everyOrderOfThreeEvents() async throws {
    var walk = ClaudeMCPWalk()
    try await walk.run(events: 3)
    print("WALK \(walk.visited.count) states, \(walk.syncs) syncs")
    for (problem, order) in walk.problems.sorted(by: { $0.key < $1.key }) {
      Issue.record("\(problem): \(order.joined(separator: ", "))")
    }
    #expect(walk.visited.count > 1000)
    #expect(walk.staysGone > 0)
  }
}

nonisolated struct ClaudeMCPWalk {
  static let accounts = [ClaudeMCPBench.main, ClaudeMCPBench.work, ClaudeMCPBench.new]
  static let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true"]
  static let settings: [String: [JSONValue]] = [
    "x": [one, ["type": "stdio", "command": "/usr/bin/false"]], "z": [one],
  ]

  struct Place: Hashable, Sendable {
    var id: ClaudeAccountID
    var name: String
  }

  struct World: Hashable, Sendable {
    var disk = MadeUpClaudeDisk()
    var listed: Set<ClaudeAccountID> = ["main", "work"]
    /// An account added again is a new one, with an id of its own.
    var wasAdded = false
    /// Where a person removed a server Kage had seen there, while Kage wasn't writing it.
    var removed: Set<Place> = []
    /// Where a person's change makes it right that a server is missing.
    var mayMiss: Set<Place> = []
    var emptied: Set<Place> = []

    func has(_ place: Place) -> Bool { disk.servers[place.id]?[place.name] != nil }
    var accounts: [ClaudeAccount] { ClaudeMCPWalk.accounts.filter { listed.contains($0.id) } }
    var places: [Place] { accounts.flatMap { [Place(id: $0.id, name: "x"), Place(id: $0.id, name: "z")] } }
    var record: ClaudeMCPSyncRecord? { ClaudeMCPBench(disk).record }
  }

  private(set) var visited: Set<World> = []
  private(set) var problems: [String: [String]] = [:]
  private(set) var syncs = 0
  private(set) var staysGone = 0

  mutating func run(events: Int) async throws {
    var synced = World()
    synced.disk.servers = ["main": ["x": Self.one, "z": Self.one]]
    _ = try await sync(&synced, stopAfter: nil, [])
    var firstLaunch = World()
    firstLaunch.disk.servers = ["main": ["x": Self.one]]
    var layer: [(World, [String])] = [(synced, ["everything synced"]), (firstLaunch, ["main has x"])]
    for depth in 1...events {
      var next: [(World, [String])] = []
      for (world, order) in layer {
        for (after, event) in try await following(world, order) where visited.insert(after).inserted {
          let order = order + [event]
          try await judge(after, order)
          if depth < events { next.append((after, order)) }
        }
      }
      layer = next
    }
  }

  private mutating func following(_ world: World, _ order: [String]) async throws -> [(World, String)] {
    var all = changes(by: world)
    var synced = world
    let steps = try await sync(&synced, stopAfter: nil, order)
    all.append((synced, "a sync"))
    for step in 1..<max(steps, 1) {
      var stopped = world
      _ = try await sync(&stopped, stopAfter: step, order)
      all.append((stopped, "a sync stopped after step \(step)"))
    }
    return all
  }

  private func changes(by world: World) -> [(World, String)] {
    var all: [(World, String)] = []
    func add(_ event: String, _ change: (inout World) -> Void) {
      var after = world
      change(&after)
      all.append((after, event))
    }
    let record = world.record
    for place in world.places {
      let mark = ClaudeMCPMark.of(world.disk.servers[place.id]?[place.name])
      for (index, settings) in (Self.settings[place.name] ?? []).enumerated() where mark != ClaudeMCPMark.of(settings) {
        add("a person sets \(place.name) to \(index + 1) in \(place.id)") { after in
          let hadKey = after.disk.servers[place.id] != nil
          after.disk.servers[place.id, default: [:]][place.name] = settings
          if !hadKey { after.mayMiss.formUnion(after.emptied.filter { $0.id == place.id }) }
          for set in [\World.removed, \.mayMiss, \.emptied] { after[keyPath: set].remove(place) }
        }
      }
      guard world.has(place) else { continue }
      add("a person removes \(place.name) in \(place.id)") { after in
        after.disk.servers[place.id]?[place.name] = nil
        after.mayMiss.insert(place)
        let known = record?.accounts[place.id]
        let isAfterAnUnseenAdd = known?.writing.values.contains(where: \.addBegan) == true
        if known?.lastRead[place.name] != nil, known?.writing[place.name] == nil, !isAfterAnUnseenAdd {
          after.removed.insert(place)
        }
      }
    }
    for id in world.accounts.map(\.id) {
      if world.disk.servers[id] != nil {
        add("\(id)'s folder is made anew") { after in
          after.emptied.formUnion(after.places.filter { $0.id == id && (after.has($0) || after.mayMiss.contains($0)) })
          after.disk.servers[id] = nil
          after.removed = after.removed.filter { $0.id != id }
          after.mayMiss = after.mayMiss.filter { $0.id != id }
        }
      }
      if id != "main" { add("\(id) is removed in Kage") { $0.listed.remove(id) } }
    }
    if !world.wasAdded {
      for own in [nil, Self.settings["x"]?.last] {
        add("a new account is added \(own == nil ? "without servers" : "with its own x")") { after in
          after.listed.insert("new")
          after.wasAdded = true
          after.disk.servers["new"] = own.map { ["x": $0] }
        }
      }
    }
    return all
  }

  /// Whatever happened: when nobody changes anything more, the next full sync settles it and the one after it is quiet.
  private mutating func judge(_ world: World, _ order: [String]) async throws {
    var after = world
    _ = try await sync(&after, stopAfter: nil, order)
    let held = Set(world.places.filter(world.has).map(\.name))
      .union(world.record?.accounts.filter { world.listed.contains($0.key) }.values.flatMap(\.writing.keys) ?? [])
    for place in after.places where held.contains(place.name) && !after.has(place) && !world.mayMiss.contains(place) {
      report("a server is missing without a person", order + ["\(place)"])
    }
    for place in world.removed where after.listed.contains(place.id) {
      if after.has(place) { report("a removed server comes back", order) } else { staysGone += 1 }
    }
    for name in ["x", "z"] {
      let marks = Set(
        after.accounts.compactMap { after.disk.servers[$0.id]?[name] }.map { ClaudeMCPMark.of($0) })
      if marks.count > 1 { report("the accounts differ", order) }
    }
    let bench = ClaudeMCPBench(after.disk)
    try await bench.sync(after.accounts)
    syncs += 1
    if !bench.commands.isEmpty { report("the sync after it writes again", order) }
  }

  private mutating func report(_ problem: String, _ order: [String]) {
    if problems[problem].map({ $0.count > order.count }) != false { problems[problem] = order }
  }

  /// The main rule, at every stop: a server Kage took out is back, or written down as owed with its settings before.
  private mutating func sync(_ world: inout World, stopAfter: Int?, _ order: [String]) async throws -> Int {
    let before = world
    let bench = ClaudeMCPBench(world.disk, stopAfter: stopAfter)
    do { try await bench.sync(world.accounts) } catch is ClaudeMCPBench.Stopped {}
    world.disk = bench.disk
    syncs += 1
    if !bench.undecided.isEmpty {
      report("left to the next read though no look found a change", order + ["stopped after \(stopAfter ?? 0)"])
    }
    for place in world.places where before.has(place) && !world.has(place) {
      let writing = bench.record?.accounts[place.id]?.writing[place.name]
      let settings = before.disk.servers[place.id]?[place.name]
      let isKept = bench.removed?.servers.contains { $0.name == place.name && $0.settings == settings } == true
      if writing?.before != settings || !isKept || stopAfter == nil {
        report("a server is taken out and not owed", order + ["stopped after \(stopAfter ?? 0)"])
      }
    }
    for set in [\World.removed, \.mayMiss, \.emptied] {
      world[keyPath: set] = world[keyPath: set].filter { !world.has($0) }
    }
    return bench.steps
  }
}
