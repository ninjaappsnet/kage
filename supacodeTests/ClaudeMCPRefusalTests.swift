import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Settings Claude Code refuses, in the trial or in the account itself.
extension ClaudeMCPParticipationTests {
  private static let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private static let other: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]
  private static let refused: JSONValue = ["type": "gopher", "url": "https://e.invalid"]
  private static let both = [ClaudeMCPBench.main, ClaudeMCPBench.work]

  private static func synced(_ servers: [String: JSONValue]) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": servers]))
    try await bench.sync(both)
    bench.forgetCommands()
    return bench
  }

  @Test func whatClaudeCodeSavesShorterIsNoEdit() async throws {
    let bench = try await Self.synced(["x": Self.one])
    let full: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": [], "disabled": true]
    bench.disk.servers["main"]?["x"] = full
    for _ in 1...3 { try await bench.sync(Self.both) }
    #expect(bench.servers(ClaudeMCPBench.main)["x"] == full)
    #expect(bench.servers(ClaudeMCPBench.work)["x"] == Self.other)
    #expect(bench.commands == ["remove x from work", "add x to work"])
  }

  @Test func refusedSettingsAreTriedOnceAndAgainWhenTheyChange() async throws {
    let bench = try await Self.synced(["x": Self.one])
    bench.disk.servers["main"]?["x"] = Self.refused
    for _ in 1...3 { try await bench.sync(Self.both) }
    #expect(bench.commands.isEmpty)
    #expect(bench.trials == ["x for work"])
    #expect(bench.servers(ClaudeMCPBench.main)["x"] == Self.refused)
    #expect(bench.servers(ClaudeMCPBench.work)["x"] == Self.one)
    #expect(try bench.lines(Self.both).first?.hasPrefix("Claude Code refuses the settings of x in Work.") == true)
    bench.disk.servers["main"]?["x"] = Self.other
    try await bench.sync(Self.both)
    #expect(bench.servers(ClaudeMCPBench.work)["x"] == Self.other)
    #expect(try bench.lines(Self.both).allSatisfy { !$0.contains("refuses") })
  }

  @Test func aRefusedServerHoldsUpNoOther() async throws {
    let bench = try await Self.synced([:])
    bench.disk.servers["main"] = ["a": Self.refused, "b": Self.one, "c": Self.one, "d": Self.other]
    bench.refuse { [other = Self.other] _, settings in settings == other }
    try await bench.sync(Self.both)
    #expect(bench.servers(ClaudeMCPBench.work).keys.sorted() == ["b", "c"])
  }

  @Test func whatTheAccountRefusesAfterAGoodTrialGetsTheSettingsBeforeBackAndIsRemembered() async throws {
    let bench = try await Self.synced(["x": Self.one])
    bench.disk.servers["main"]?["x"] = Self.other
    bench.refuse { [other = Self.other] _, settings in settings == other }
    for _ in 1...3 { try await bench.sync(Self.both) }
    #expect(bench.servers(ClaudeMCPBench.work)["x"] == Self.one)
    #expect(bench.commands == ["remove x from work", "add x to work", "add x to work"])
    #expect(try bench.lines(Self.both).contains { $0.hasPrefix("Claude Code refuses the settings of x in Work.") })
  }

  @Test func aServerTheAccountRefusesInBothFormsIsOwedAndOnlyEverAdded() async throws {
    let bench = try await Self.synced(["x": Self.one])
    bench.disk.servers["main"]?["x"] = Self.other
    bench.refuse { id, _ in id == "work" }
    try await bench.sync(Self.both)
    #expect(bench.commands == ["remove x from work", "add x to work", "add x to work"])
    bench.forgetCommands()
    for _ in 1...2 { try await bench.sync(Self.both) }
    #expect(bench.commands == Array(repeating: "add x to work", count: 4))
    #expect(try bench.lines(Self.both).contains { $0.hasPrefix("Kage couldn't add x to Work yet") })
    bench.refuse { _, _ in false }
    try await bench.sync(Self.both)
    #expect(bench.servers(ClaudeMCPBench.work)["x"] == Self.other)
    #expect(try bench.lines(Self.both).allSatisfy { !$0.contains("couldn't add") })
  }

  @Test(arguments: ["-x", "--scope", "a b", "a.b", "a/b", "é", ""]) func aNameClaudeDoesNotTakeReachesNoCommand(
    _ name: String
  ) async throws {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": [name: Self.one, "good": Self.one]]))
    for _ in 1...2 { try await bench.sync(Self.both) }
    #expect(bench.commands == ["add good to work"])
    #expect(bench.trials == ["good for work"])
    #expect(try bench.lines(Self.both).first?.hasPrefix("Kage can't copy \(name) to Work: a name can only") == true)
  }

  @Test func theTrialIsAnEmptyPrivateFolderThatLinksToTheSettingsAndIsGoneAfterwards() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folder = home.appending(path: "work", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let account = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: folder.path(percentEncoded: false))
    let trial = ClaudeMCPTrial(parent: home.appending(path: "trials", directoryHint: .isDirectory))
    let leftover = trial.parent.appending(path: "leftover")
    try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
    for hasSettings in [false, true] {
      let settings = folder.appending(path: "settings.json")
      if hasSettings { try Data("{}".utf8).write(to: settings) }
      let saved = try await trial.run("x", for: account) { tried in
        let path = try #require(tried.configDirectoryPath)
        #expect(!path.hasSuffix("/"))
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
        let names = try FileManager.default.contentsOfDirectory(atPath: path)
        #expect(names == (hasSettings ? ["settings.json"] : []))
        if hasSettings {
          let target = try FileManager.default.destinationOfSymbolicLink(atPath: path + "/settings.json")
          #expect(target == settings.path)
        }
        try Data(#"{"mcpServers":{"x":{"command":"c"}}}"#.utf8).write(to: tried.globalStateURL())
        return true
      }
      #expect(saved == ["command": "c"])
      #expect(!FileManager.default.fileExists(atPath: trial.parent.path))
    }
    await #expect(throws: ClaudeMCPBench.Refused.self) {
      _ = try await trial.run("x", for: account) { _ in throw ClaudeMCPBench.Refused() }
    }
    #expect(!FileManager.default.fileExists(atPath: trial.parent.path))
    let refused = try await trial.run("x", for: account) { _ in false }
    #expect(refused == nil)
  }

  @Test func theTrialLiesInTheUsersOwnTemporaryFolder() {
    let own = FileManager.default.temporaryDirectory.path(percentEncoded: false)
    #expect(ClaudeMCPTrial.parent.path(percentEncoded: false).hasPrefix(own))
    #expect(!own.hasPrefix("/tmp") && !own.hasPrefix("/private/tmp"))
  }

  @Test func anAccountsFolderIsReachableWhenItIsThere() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let account = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: folder.path(percentEncoded: false))
    let isReachable = ClaudeAccountsClient.liveValue.isConfigFolderReachable
    #expect(!isReachable(account))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(isReachable(account))
    #expect(isReachable(.main()))
  }
}
