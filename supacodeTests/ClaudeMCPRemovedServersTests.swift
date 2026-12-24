import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

nonisolated struct ClaudeMCPRemovedServersTests {
  private let main = ClaudeMCPBench.main
  private let work = ClaudeMCPBench.work
  private let new = ClaudeMCPBench.new
  private let one: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "args": []]
  private let other: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "args": []]
  private let day: TimeInterval = 24 * 60 * 60
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func synced(_ servers: [String: JSONValue], _ accounts: [ClaudeAccount]) async throws -> ClaudeMCPBench {
    let bench = ClaudeMCPBench(MadeUpClaudeDisk(servers: ["main": servers]))
    try await bench.sync(accounts, now: start)
    bench.forgetCommands()
    return bench
  }

  @Test func whatKageTakesOutOrReplacesIsKeptWithNameSettingsDateAndAccount() async throws {
    let bench = try await synced(["gone": one, "edited": one, "left": one], [main, work])
    bench.disk.servers["main"]?["gone"] = nil
    bench.disk.servers["main"]?["edited"] = other
    try await bench.sync([main, work], now: start + day)
    let kept = try #require(bench.removed?.servers)
    #expect(kept.map(\.name).sorted() == ["edited", "gone"])
    for server in kept {
      #expect(server.settings == one)
      #expect(
        server.places == [
          .init(accountID: "work", account: "Work", date: start + day, wasReplaced: server.name == "edited")
        ])
    }
  }

  @Test func ofTwoDifferentEditsTheOneThatLosesIsKept() async throws {
    let bench = try await synced(["x": one], [main, work])
    let third: JSONValue = ["type": "http", "url": "https://e.invalid"]
    bench.disk.servers = ["main": ["x": third], "work": ["x": other]]
    try await bench.sync([main, work])
    #expect(bench.removed?.servers.map(\.settings) == [other])
  }

  @Test func theSameSettingsAreKeptOncePerServer() async throws {
    let bench = try await synced(["x": one], [main, work, new])
    bench.disk.servers["main"] = [:]
    try await bench.sync([main, work, new])
    #expect(bench.removed?.servers.count == 1)
    #expect(bench.removed?.servers.first?.places.map(\.accountID) == ["work", "new"])
  }

  @Test func whenItCantBeKeptNothingIsRemovedOrReplaced() async throws {
    let bench = try await synced(["x": one, "y": one], [main, work])
    bench.disk.servers["main"] = ["y": other]
    bench.refuseToKeep()
    await #expect(throws: (any Error).self) { try await bench.sync([main, work]) }
    #expect(bench.servers(work) == ["x": one, "y": one])
    #expect(bench.commands.isEmpty)
  }

  @Test func itIsKeptBeforeTheFirstCommand() async throws {
    let bench = try await synced(["x": one], [main, work])
    bench.disk.servers["main"] = [:]
    var stop = 1
    while true {
      let stopped = ClaudeMCPBench(bench.disk, stopAfter: stop)
      do {
        try await stopped.sync([main, work])
        break
      } catch is ClaudeMCPBench.Stopped {}
      #expect(stopped.commands.isEmpty || stopped.removed?.servers.first?.settings == one, "after step \(stop)")
      stop += 1
    }
  }

  @Test func entriesGoAfterNinetyDaysAlsoWhenNothingElseHappens() async throws {
    let bench = try await synced(["x": one], [main, work])
    bench.disk.servers["main"] = [:]
    try await bench.sync([main, work], now: start)
    try await bench.sync([main, work], now: start + 89 * day)
    #expect(bench.removed?.servers.count == 1)
    try await bench.sync([main, work], now: start + 90 * day)
    #expect(bench.removed?.servers.isEmpty == true)
  }

  @Test func settingsSaysWhichServersInHowManyAccountsAndUntilWhen() async throws {
    let bench = try await synced(["alpha": one, "beta": one, "gamma": one], [main, work, new])
    bench.disk.servers["main"] = ["gamma": other]
    bench.disk.servers["work"]?["beta"] = nil
    try await bench.sync([main, work, new], now: start)
    let notice = try #require(bench.removed?.notice)
    #expect(notice.removed == ["alpha": 2, "beta": 1])
    #expect(notice.replaced == ["gamma": 2])
    let until = (start + 90 * day).formatted(date: .long, time: .omitted)
    #expect(
      notice.text(file: "~/.config/kage/claude-mcp-removed.json") == """
        On \(start.formatted(date: .long, time: .omitted)) Kage removed alpha from 2 accounts and beta from 1 account \
        and replaced the settings of gamma in 2 accounts. The settings before are kept until \
        \(until) in ~/.config/kage/claude-mcp-removed.json.
        """)
  }

  @Test func theLineOfOneKindNamesOnlyThatKind() async throws {
    let day = start.formatted(date: .long, time: .omitted)
    let kinds: [(settings: JSONValue?, words: String)] = [
      (.none, "removed x from 1 account."), (other, "replaced the settings of x in 1 account."),
    ]
    for (settings, words) in kinds {
      let bench = try await synced(["x": one], [main, work])
      bench.disk.servers["main"]?["x"] = settings
      try await bench.sync([main, work], now: start)
      let text = try #require(bench.removed?.notice).text(file: "f")
      #expect(text.hasPrefix("On \(day) Kage \(words) The settings before"))
    }
  }

  @Test func aSyncThatStoppedAndTheNextOneOfThatDayAreNamedTogether() async throws {
    let morning = Calendar.current.startOfDay(for: start) + 10 * 60 * 60
    let bench = try await synced(["x": one, "y": one], [main, work, new])
    bench.disk.servers["main"] = [:]
    var stop = 1
    var stopped = bench
    while stopped.commands.isEmpty {
      stopped = ClaudeMCPBench(bench.disk, stopAfter: stop)
      await #expect(throws: ClaudeMCPBench.Stopped.self) { try await stopped.sync([main, work, new], now: morning) }
      stop += 1
    }
    let retry = ClaudeMCPBench(stopped.disk)
    try await retry.sync([main, work, new], now: morning + 5 * 60 * 60)
    #expect(retry.removed?.notice?.removed == ["x": 2, "y": 2])
  }

  @Test func onlyTheLastSyncThatTookSomethingOutIsNamed() async throws {
    let bench = try await synced(["x": one, "y": one], [main, work])
    bench.disk.servers["main"]?["x"] = nil
    try await bench.sync([main, work], now: start + day)
    bench.disk.servers["work"]?["y"] = nil
    try await bench.sync([main, work], now: start + 2 * day)
    #expect(bench.removed?.notice?.removed == ["y": 1])
    try await bench.sync([main, work], now: start + 3 * day)
    #expect(bench.removed?.notice?.removed == ["y": 1])
  }

  @Test func allThreeFilesAreTheirOwnersOnlyAlsoAfterASecondSave() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func mode(_ url: URL) throws -> Int? {
      try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
    let accounts = folder.appending(path: "claude-accounts.json")
    try Data("{}".utf8).write(to: accounts)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: accounts.path)
    try withDependencies {
      $0.claudePrivateFileStorage = ClaudePrivateFileStorageKey.liveValue
      $0.settingsFileStorage = SettingsFileStorageKey.liveValue
    } operation: {
      let records = ClaudePrivateFile<ClaudeMCPSyncRecord>(url: folder.appending(path: "claude-mcp-servers.json"))
      let removed = ClaudePrivateFile<ClaudeMCPRemovedServers>(url: folder.appending(path: "claude-mcp-removed.json"))
      @Shared(ClaudeAccountsFileKey(url: accounts)) var file = ClaudeAccountsFile()
      for round in 1...2 {
        try records.save(ClaudeMCPSyncRecord(agreed: ["x": one]))
        try removed.save(ClaudeMCPRemovedServers())
        $file.withLock { $0.mainAccountName = "Round \(round)" }
        for url in [records.url, removed.url, accounts] {
          let mode = try mode(url)
          #expect(mode == 0o600, "\(url.lastPathComponent), save \(round)")
        }
      }
      let record = try records.load()
      #expect(record == ClaudeMCPSyncRecord(agreed: ["x": one]))
    }
  }
}

/// A made-up server's settings are nowhere to be found after everything Kage does with them.
extension ClaudeMCPRemovedServersTests {
  private static let work = ClaudeMCPBench.work

  @MainActor @Test(.dependencies) func settingsReachNoLogErrorSettingsLineNotificationOrSnapshot() async throws {
    let secret = "kagesetting\(UUID().uuidString.prefix(8))"
    let settings: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "env": ["KEY": .string(secret)]]
    let edited: JSONValue = ["type": "stdio", "command": "/usr/bin/false", "env": ["KEY": .string(secret)]]
    let disk = LockIsolated<[String: [String: JSONValue]]>(["main": ["x": settings]])
    let shown = LockIsolated<[String]>([])
    let start = Date()
    let state = ClaudeAccountsFeature.State()
    state.$file.withLock { $0.accounts = [Self.work] }
    let written = try await StandardOutput.written {
      let store = Store(initialState: state) {
        ClaudeAccountsFeature()
      } withDependencies: {
        $0.date = .constant(start)
        $0[ClaudeAccountsClient.self].readMCPServers = { account in disk.value[account.id] }
        $0[ClaudeAccountsClient.self].addMCPServer = { account, name, settings in
          disk.withValue { $0[account.id, default: [:]][name] = settings }
        }
        $0[ClaudeAccountsClient.self].removeMCPServer = { account, name in
          disk.withValue { $0[account.id]?[name] = nil }
        }
        $0[SystemNotificationClient.self].send = { title, body, _ in shown.withValue { $0 += [title, body] } }
      }
      for main in [["x": settings], ["x": edited], [:]] {
        disk.withValue { $0["main"] = main }
        await store.send(.syncMCPServersButtonTapped).finish()
        let lines = store.withState { [$0.mcpRemoved?.text(file: "~/file") ?? "", "\($0.mcpSync)"] }
        shown.withValue { $0 += lines }
        let snapshot = HostSnapshotBuilder.build(
          HostSnapshotBuilder.Inputs(
            repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], zmxPath: nil, cliPath: "/c",
            kageVersion: "1", machineName: "Mini",
            claudeAccounts: HostSnapshotBuilder.claudeAccounts(file: store.withState(\.file), usages: [:]),
            claudeAccountsFile: store.withState(\.file)))
        let json = try HostSnapshotBuilder.encodeJSON(snapshot)
        shown.withValue { $0.append(json) }
      }
      #expect(store.withState { $0.mcpRemoved?.removed } == ["x": 1])
    }
    #expect(disk.value["work"] == [:])
    #expect(!written.contains(secret))
    let logged = try CommandLeavesNoTraceTests.logged(since: start)
    #expect(!logged.contains { $0.contains(secret) })
    #expect(!shown.value.contains { $0.contains(secret) })
  }

  @MainActor
  @Test(arguments: [
    ("", ""), ("Invalid configuration: KEY", ""), ("", "Invalid configuration: KEY"),
  ]) func addJSONFailsAndTheErrorHoldsNoSettings(_ error: String, _ output: String) async throws {
    let secret = "kagesetting\(UUID().uuidString.prefix(8))"
    let settings: JSONValue = ["type": "stdio", "command": "/usr/bin/true", "env": ["KEY": .string(secret)]]
    let shell = ShellClient(
      run: { _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) },
      runLoginImpl: { executable, _, _, _ in
        if executable.lastPathComponent == "which" {
          return ShellOutput(stdout: "/usr/bin/true", stderr: "", exitCode: 0)
        }
        throw ShellClientError(
          command: "claude \(secret)", stdout: output.replacing("KEY", with: secret),
          stderr: error.replacing("KEY", with: secret), exitCode: 1)
      })
    await withDependencies {
      $0.shellClient = shell
    } operation: {
      do {
        try await ClaudeAccountsClient.liveValue.addMCPServer(Self.work, "x", settings)
        Issue.record("no error")
      } catch {
        #expect(!error.localizedDescription.contains(secret))
        #expect(!"\(error)".contains(secret))
        #expect(error.localizedDescription == "Claude Code couldn't add the MCP server x to Work.")
      }
    }
  }

  @MainActor
  @Test func removingFailsAndTheErrorRepeatsNothingClaudePrinted() async throws {
    let secret = "kagesetting\(UUID().uuidString.prefix(8))"
    let shell = ShellClient(
      run: { _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) },
      runLoginImpl: { executable, _, _, _ in
        if executable.lastPathComponent == "which" {
          return ShellOutput(stdout: "/usr/bin/true", stderr: "", exitCode: 0)
        }
        throw ShellClientError(command: "claude", stdout: secret, stderr: secret, exitCode: 1)
      })
    await withDependencies {
      $0.shellClient = shell
    } operation: {
      do {
        try await ClaudeAccountsClient.liveValue.removeMCPServer(Self.work, "x")
        Issue.record("no error")
      } catch {
        #expect(!"\(error)".contains(secret))
        #expect(error.localizedDescription == "Claude Code couldn't remove the MCP server x from Work.")
      }
    }
  }
}
