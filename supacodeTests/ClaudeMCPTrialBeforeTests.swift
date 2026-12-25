import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Before a replacement Kage also tries the settings it is about to take out.
extension ClaudeMCPParticipationTests {
  private static let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private static let two: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]
  private static let refused: JSONValue = ["type": "gopher", "url": "https://e.invalid"]

  private static let main = ClaudeMCPBench.main
  private static let work = ClaudeMCPBench.work
  private static let three: JSONValue = ["type": "http", "url": "https://e.invalid"]

  /// main was edited, work still has the settings before.
  private static func edited() async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": ["x": Self.one]]))
    try await bench.sync([main, work])
    bench.disk.servers["main"]?["x"] = Self.two
    bench.forgetCommands()
    return bench
  }

  @Test func bothTrialsRunBeforeTheServerIsTakenOut() async throws {
    let bench = try await Self.edited()
    let whole = ClaudeMCPBench(bench.disk)
    try await whole.sync([Self.main, Self.work])
    #expect(whole.trials == ["x for work", "x for work"])
    #expect(whole.commands == ["remove x from work", "add x to work"])
    let removal = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    let stopped = ClaudeMCPBench(bench.disk, stopAfter: removal)
    try? await stopped.sync([Self.main, Self.work])
    #expect(stopped.trials.count == 2)
  }

  @Test func whenItIsRefusedNothingIsTakenOutAndItIsNotTriedAgain() async throws {
    let bench = try await Self.edited()
    bench.tryWith { [one = Self.one] in $0 == one ? nil : ClaudeStandIn.saved($0) }
    for _ in 1...3 { try await bench.sync([Self.main, Self.work]) }
    #expect(bench.commands.isEmpty)
    #expect(bench.trials == ["x for work", "x for work"])
    #expect(bench.servers(Self.work)["x"] == Self.one)
    #expect(bench.servers(Self.main)["x"] == Self.two)
    let lines = try bench.lines([Self.main, Self.work])
    #expect(lines.contains { $0.hasPrefix("Claude Code refuses the settings of x in Work.") })
    bench.tryWith(ClaudeStandIn.saved)
    bench.disk.servers["main"]?["x"] = Self.three
    try await bench.sync([Self.main, Self.work])
    #expect(bench.servers(Self.work)["x"] == Self.three)
  }

  @Test func whenItBreaksNothingIsTakenOutAndTheNextSyncReplaces() async throws {
    let bench = try await Self.edited()
    bench.tryWith { [one = Self.one] in
      if $0 == one { throw ClaudeMCPBench.Refused() }
      return ClaudeStandIn.saved($0)
    }
    await #expect(throws: ClaudeMCPBench.Refused.self) { try await bench.sync([Self.main, Self.work]) }
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Self.work)["x"] == Self.one)
    bench.tryWith(ClaudeStandIn.saved)
    try await bench.sync([Self.main, Self.work])
    #expect(bench.servers(Self.work)["x"] == Self.two)
  }

  @Test func whenKageIsStoppedAroundItTheServerIsThereOrOwed() async throws {
    let bench = try await Self.edited()
    let whole = ClaudeMCPBench(bench.disk)
    try await whole.sync([Self.main, Self.work])
    for stop in 1...whole.steps {
      let stopped = ClaudeMCPBench(bench.disk, stopAfter: stop)
      try? await stopped.sync([Self.main, Self.work])
      let isOwed = stopped.record?.accounts["work"]?.writing["x"]?.before == Self.one
      #expect(stopped.servers(Self.work)["x"] != nil || isOwed, "stopped after step \(stop)")
      if stopped.trials.count < 2 { #expect(stopped.commands.isEmpty, "stopped after step \(stop)") }
      let after = ClaudeMCPBench(stopped.disk)
      try await after.sync([Self.main, Self.work])
      #expect(after.servers(Self.work)["x"] == Self.two, "stopped after step \(stop)")
    }
  }

  @Test func aPutBackNeedsNoTrialOfItsOwn() async throws {
    let bench = try await Self.edited()
    let whole = ClaudeMCPBench(bench.disk)
    try await whole.sync([Self.main, Self.work])
    let removal = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    let stopped = ClaudeMCPBench(bench.disk, stopAfter: removal)
    try? await stopped.sync([Self.main, Self.work])
    #expect(stopped.servers(Self.work)["x"] == nil)
    stopped.disk.servers["main"]?["x"] = Self.refused
    let after = ClaudeMCPBench(stopped.disk)
    after.tryWith { [one = Self.one] in
      if $0 == one { throw ClaudeMCPBench.Refused() }
      return ClaudeStandIn.saved($0)
    }
    try await after.sync([Self.main, Self.work])
    #expect(after.trials == ["x for work"])
    #expect(after.commands == ["add x to work"])
    #expect(after.servers(Self.work)["x"] == Self.one)
  }

  @Test func anEditWhileItRunsIsNotWrittenOver() async throws {
    let bench = try await Self.edited()
    bench.beforeWriting(to: "work") { [three = Self.three] in $0.servers["work"]?["x"] = three }
    try await bench.sync([Self.main, Self.work])
    #expect(bench.commands.isEmpty)
    #expect(bench.servers(Self.work)["x"] == Self.three)
  }
}
