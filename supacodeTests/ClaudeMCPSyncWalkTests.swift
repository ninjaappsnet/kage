import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Walks the real sync through every order of four events over made-up accounts, with a stop after every single step.
/// Mirrors formal/claude-mcp-servers/Servers.tla.
nonisolated struct ClaudeMCPSyncWalkTests {
  @Test(.timeLimit(.minutes(20))) func everyOrderOfFourEvents() async throws {
    var walk = ClaudeMCPWalk()
    try await walk.run(events: 4)
    print("WALK \(walk.visited.count) states, \(walk.syncs) syncs, open loss seen \(walk.openLosses) times")
    for (problem, order) in walk.problems.sorted(by: { $0.key < $1.key }) {
      Issue.record("\(problem): \(order.joined(separator: ", "))")
    }
    #expect(walk.openLosses > 0)
  }
}

nonisolated struct ClaudeMCPWalk {
  static let accounts = [ClaudeMCPBench.main, ClaudeMCPBench.work, ClaudeMCPBench.new]
  static let settings: [JSONValue] = [
    ["type": "stdio", "command": "/usr/bin/true"], ["type": "stdio", "command": "/usr/bin/false"],
  ]
  static let name = "x"

  struct World: Hashable, Sendable {
    var disk = MadeUpClaudeDisk()
    var listed: Set<ClaudeAccountID> = ["main", "work"]
    /// An account added again is a new one, with an id of its own.
    var wasAdded = false
    /// Accounts that had the server at their own last finished sync.
    var had: Set<ClaudeAccountID> = []
    var removedByPerson: Set<ClaudeAccountID> = []
    var madeAnew: Set<ClaudeAccountID> = []
    var openLoss: Set<ClaudeAccountID> = []
    var removalDecided = false
    var openLossDecided = false
    /// Held by somebody, or taken out by a sync that was stopped.
    var heldByStoppedSync = false
    /// What Kage can have seen or been writing there: after a stop it can't tell its own from the same by a person.
    var lastSeen: [ClaudeAccountID: Set<String>] = [:]

    func mark(_ id: ClaudeAccountID) -> String { ClaudeMCPMark.of(disk.servers[id]?[name]) }
    func has(_ id: ClaudeAccountID) -> Bool { disk.servers[id]?[name] != nil }
    var isHeld: Bool { heldByStoppedSync || listed.contains(where: has) }
    var isRemovalAllowed: Bool {
      removalDecided || !listed.intersection(had).intersection(removedByPerson).filter { !has($0) }.isEmpty
    }
    var isOpenLoss: Bool {
      openLossDecided || !listed.intersection(had).intersection(openLoss).filter { !has($0) }.isEmpty
    }
    var hasEdit: Bool {
      listed.contains { id in has(id) && lastSeen[id].map { !$0.contains(mark(id)) } == true }
    }
    var accounts: [ClaudeAccount] { ClaudeMCPWalk.accounts.filter { listed.contains($0.id) } }
  }

  private(set) var visited: Set<World> = []
  private(set) var problems: [String: [String]] = [:]
  private(set) var openLosses = 0
  private(set) var syncs = 0

  mutating func run(events: Int) async throws {
    var synced = World()
    synced.disk.servers = ["main": [Self.name: Self.settings[0]], "work": [:]]
    try await fullSync(&synced)
    var layer: [(World, [String])] = [(World(), []), (synced, ["everything synced"])]
    var firstLaunch = World()
    firstLaunch.disk.servers = ["main": [Self.name: Self.settings[0]]]
    layer.append((firstLaunch, ["main has x"]))
    for (world, order) in layer { try await judge(world, order) }
    for depth in 1...events {
      var next: [(World, [String])] = []
      for (world, order) in layer {
        for (after, event) in try await following(world) where visited.insert(after).inserted {
          let order = order + [event]
          try await judge(after, order)
          if depth < events { next.append((after, order)) }
        }
      }
      layer = next
    }
  }

  private func following(_ world: World) async throws -> [(World, String)] {
    var all: [(World, String)] = []
    func add(_ event: String, _ change: (inout World) -> Void) {
      var after = world
      change(&after)
      all.append((after, event))
    }
    for id in world.accounts.map(\.id) {
      for (index, settings) in Self.settings.enumerated() where world.mark(id) != ClaudeMCPMark.of(settings) {
        add("a person sets x to \(index + 1) in \(id)") { after in
          after.disk.servers[id, default: [:]][Self.name] = settings
          after.removedByPerson.remove(id)
          after.madeAnew.remove(id)
          after.openLoss.remove(id)
        }
      }
      if world.has(id) {
        add("a person removes x in \(id)") { after in
          after.disk.servers[id]?[Self.name] = nil
          after.removedByPerson.insert(id)
          after.heldByStoppedSync = false
        }
      }
      if world.disk.servers[id] != nil {
        add("\(id)'s folder is made anew") { after in
          after.disk.servers[id] = nil
          after.madeAnew.insert(id)
          after.removedByPerson.remove(id)
          after.openLoss.remove(id)
        }
      } else {
        add("another server is added in \(id)") { after in
          after.disk.servers[id] = [:]
          if after.madeAnew.contains(id) { after.openLoss.insert(id) }
        }
      }
      if id != "main" {
        add("\(id) is removed in Kage") { $0.listed.remove(id) }
      }
      add("\(id) logs out") { _ in }
    }
    if !world.wasAdded {
      let own: [MadeUpClaudeDisk.Servers?] = [nil] + Self.settings.map { [Self.name: $0] }
      for servers in own {
        add("a new account is added \(servers == nil ? "without servers" : "with its own x")") { after in
          after.listed.insert("new")
          after.wasAdded = true
          after.disk.servers["new"] = servers
        }
      }
    }
    var synced = world
    let steps = try await sync(&synced, stopAfter: nil)
    all.append((synced, "a sync"))
    for step in 1..<max(steps, 1) {
      var stopped = world
      _ = try await sync(&stopped, stopAfter: step)
      all.append((stopped, "a sync stopped after step \(step)"))
    }
    return all
  }

  /// Whatever happened: when nobody changes anything more, two full syncs settle it.
  private mutating func judge(_ world: World, _ order: [String]) async throws {
    var after = world
    try await fullSync(&after)
    let isGone = !after.accounts.contains { after.has($0.id) }
    if world.isHeld, isGone, !world.isRemovalAllowed {
      if world.isOpenLoss { openLosses += 1 } else { report("a server is lost without a person", order) }
    }
    if isGone, world.hasEdit { report("an edit is lost to a removal", order) }
    if Set(after.accounts.map { after.mark($0.id) }).count > 1 { report("the accounts differ", order) }
    let bench = ClaudeMCPBench(after.disk)
    try await bench.sync(after.accounts)
    syncs += 2
    if !bench.commands.isEmpty { report("the sync after it writes again", order) }
  }

  private mutating func report(_ problem: String, _ order: [String]) {
    let kinds = ["is added", "made anew", "stopped", "removed in Kage"].filter { kind in
      order.contains { $0.contains(kind) && !$0.contains("another server") }
    }
    let problem = kinds.isEmpty ? problem : "\(problem) (\(kinds.joined(separator: ", ")))"
    if problems[problem].map({ $0.count > order.count }) != false { problems[problem] = order }
  }

  private mutating func fullSync(_ world: inout World) async throws {
    _ = try await sync(&world, stopAfter: nil)
  }

  private func sync(_ world: inout World, stopAfter: Int?) async throws -> Int {
    let before = world
    let bench = ClaudeMCPBench(world.disk, stopAfter: stopAfter)
    do { try await bench.sync(world.accounts) } catch is ClaudeMCPBench.Stopped {}
    world.disk = bench.disk
    let isFinished = stopAfter == nil
    let isDecided = isFinished || bench.disk.record != before.disk.record
    guard isDecided else { return bench.steps }
    let goal = ClaudeMCPMark.of(
      isFinished
        ? world.accounts.compactMap { world.disk.servers[$0.id]?[Self.name] }.first : bench.record?.agreed[Self.name])
    let isGone = goal == ClaudeMCPMark.nothing
    world.removalDecided = !isFinished && isGone && before.isRemovalAllowed
    world.openLossDecided = !isFinished && isGone && before.isOpenLoss
    world.heldByStoppedSync = !isFinished && !isGone
    for id in world.listed {
      let isEven = world.mark(id) == goal
      if isEven, !isGone { world.had.insert(id) }
      if isEven, isGone { world.had.remove(id) }
      world.lastSeen[id] = isFinished ? [world.mark(id)] : [before.mark(id), world.mark(id), goal]
      if !before.has(id) {
        world.removedByPerson.remove(id)
        world.openLoss.remove(id)
        world.madeAnew.remove(id)
      }
    }
    return bench.steps
  }
}
