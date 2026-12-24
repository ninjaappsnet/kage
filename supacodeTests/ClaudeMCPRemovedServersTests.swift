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

  @Test func whatKageReplacesIsKeptWithNameSettingsDateAndAccount() async throws {
    let bench = try await synced(["edited": one, "left": one], [main, work])
    bench.disk.servers["main"]?["edited"] = other
    try await bench.sync([main, work], now: start + day)
    #expect(
      bench.removed?.servers == [
        .init(name: "edited", settings: one, places: [.init(accountID: "work", account: "Work", date: start + day)])
      ])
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
    bench.disk.servers["main"] = ["x": other]
    try await bench.sync([main, work, new])
    #expect(bench.removed?.servers.count == 1)
    #expect(bench.removed?.servers.first?.places.map(\.accountID) == ["work", "new"])
  }

  @Test func whenItCantBeKeptNothingIsReplacedOrForgotten() async throws {
    let bench = try await synced(["x": one, "y": one], [main, work])
    bench.disk.servers["main"]?["y"] = other
    bench.refuseToKeep()
    await #expect(throws: (any Error).self) { try await bench.sync([main, work]) }
    #expect(bench.servers(work) == ["x": one, "y": one])
    #expect(bench.commands.isEmpty)
    let gone = try await synced(["x": one, "y": one], [main, work])
    gone.disk.servers = ["main": ["x": one], "work": ["x": one]]
    let record = gone.disk.record
    gone.refuseToKeep()
    await #expect(throws: (any Error).self) { try await gone.sync([main, work]) }
    #expect(gone.commands.isEmpty)
    #expect(gone.disk.record == record)
  }

  @Test func itIsKeptBeforeTheFirstCommand() async throws {
    let bench = try await synced(["x": one], [main, work])
    bench.disk.servers["main"] = ["x": other]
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

  @Test func aServerGoneFromEveryAccountIsKeptOnceBeforeKageForgetsIt() async throws {
    let bench = try await synced(["x": one, "y": other], [main, work])
    bench.disk.servers = ["main": ["y": other], "work": ["y": other]]
    var stop = 1
    while true {
      let stopped = ClaudeMCPBench(bench.disk, stopAfter: stop)
      do {
        try await stopped.sync([main, work])
        break
      } catch is ClaudeMCPBench.Stopped {}
      let isKept = stopped.removed?.servers.first?.settings == one
      #expect(isKept || stopped.record?.agreed["x"] == one, "after step \(stop)")
      try await ClaudeMCPBench(stopped.disk).sync([main, work])
      let again = ClaudeMCPBench(stopped.disk)
      for _ in 1...2 { try await again.sync([main, work]) }
      #expect(again.removed?.servers.map(\.name) == ["x"], "after step \(stop)")
      #expect(again.removed?.servers.first?.places.map(\.accountID) == [nil], "after step \(stop)")
      #expect(again.record?.agreed.keys.sorted() == ["y"], "after step \(stop)")
      stop += 1
    }
    #expect(stop > 3)
  }

  /// The model's hopeless case: main's folder goes too, and nobody takes the settings of the edit.
  @Test func aServerWhoseLastSettingsEveryAccountRefusesIsKeptAndNamed() async throws {
    let bench = try await synced(["x": one], [main, work])
    let refused: JSONValue = ["type": "gopher", "url": "https://e.invalid"]
    bench.disk.servers = ["main": ["x": refused], "work": ["x": one]]
    try await bench.sync([main, work])
    bench.disk.servers = [:]
    for _ in 1...2 { try await bench.sync([main, work]) }
    #expect(bench.commands.isEmpty)
    #expect(bench.removed?.servers.contains { $0.name == "x" && $0.settings == refused } == true)
    #expect(try bench.lines([main, work]).contains { $0.hasPrefix("x is in no account any more.") })
  }

  @Test func theRecordOfAnAccountRemovedInKageGoesWithIt() async throws {
    let bench = try await synced(["x": one], [main, work])
    #expect(bench.record?.accounts.keys.sorted() == ["main", "work"])
    try await bench.sync([main])
    #expect(bench.record?.accounts.keys.sorted() == ["main"])
  }

  @Test func whatKageKnowsHoldsNoSettingsButTheLastOfEveryServer() async throws {
    let bench = try await synced(["x": one], [main, work])
    let record = try #require(bench.record)
    #expect(record.agreed == ["x": one])
    for account in record.accounts.values {
      #expect(account.lastRead == ["x": ClaudeMCPMark.of(one)])
      #expect(account.given == ["x": ClaudeMCPMark.of(one)])
      #expect(account.writing.isEmpty)
    }
  }

  /// The settings before stand in Kage's record only while a replacement or a put-back is unfinished.
  @Test(arguments: [false, true]) func theSettingsBeforeLeaveKagesRecordWhenTheReplacementEnds(
    isRefused: Bool
  ) async throws {
    let old: JSONValue = ["type": "stdio", "command": "/made-up/before", "args": []]
    let bench = try await synced(["x": old], [main, work])
    bench.disk.servers["main"]?["x"] = other
    if isRefused { bench.refuse { [other] id, settings in id == "work" && settings == other } }
    func holdsThem(_ bench: ClaudeMCPBench) throws -> Bool {
      let record = try #require(bench.disk.record)
      return String(bytes: record, encoding: .utf8)?.contains("before\":{") == true
    }
    let whole = ClaudeMCPBench(bench.disk)
    if isRefused { whole.refuse { [other] id, settings in id == "work" && settings == other } }
    try await whole.sync([main, work])
    let removal = try #require((1...whole.steps).first { whole.commandCount(afterStep: $0) == 1 })
    let during = ClaudeMCPBench(bench.disk, stopAfter: removal)
    try? await during.sync([main, work])
    #expect(try holdsThem(during))
    #expect(try !holdsThem(whole))
    #expect(whole.servers(work)["x"] == (isRefused ? old : other))
  }

  @Test func entriesGoAfterNinetyDaysAlsoWhenNothingElseHappens() async throws {
    let bench = try await synced(["x": one], [main, work])
    bench.disk.servers["main"] = ["x": other]
    try await bench.sync([main, work], now: start)
    try await bench.sync([main, work], now: start + 89 * day)
    #expect(bench.removed?.servers.count == 1)
    try await bench.sync([main, work], now: start + 90 * day)
    #expect(bench.removed?.servers.isEmpty == true)
  }

  @Test func allThreeFilesAreTheirOwnersOnlyAlsoAfterASecondSaveAndMovedAside() throws {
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
      $0.date = .constant(start)
    } operation: {
      let records = ClaudePrivateFile(
        url: folder.appending(path: "claude-mcp-servers.json"), empty: ClaudeMCPSyncRecord())
      let removed = ClaudePrivateFile(
        url: folder.appending(path: "claude-mcp-removed.json"), empty: ClaudeMCPRemovedServers())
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
      try Data("{ not json".utf8).write(to: removed.url)
      try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: removed.url.path)
      #expect(try removed.load() == nil)
      for name in ["claude-mcp-removed.json", "claude-mcp-removed.json.unreadable-1800000000"] {
        let mode = try mode(folder.appending(path: name))
        #expect(mode == 0o600, "\(name)")
      }
    }
  }

  @Test func aFileThatCantBeReadIsMovedAsideOnceAndGoesAfterNinetyDays() throws {
    let storage = ClaudePrivateFileStorage.inMemory()
    let folder = URL(filePath: "/made-up", directoryHint: .isDirectory)
    let url = folder.appending(path: "claude-mcp-servers.json")
    let broken = Data("{ not json".utf8)
    try storage.save(broken, url)
    let file = ClaudePrivateFile(url: url, empty: ClaudeMCPSyncRecord())
    let aside = "claude-mcp-servers.json.unreadable-1800000000"
    for sync in 0...3 {
      try withDependencies {
        $0.claudePrivateFileStorage = storage
        $0.date = .constant(start + Double(sync) * 60)
      } operation: {
        let record = try file.load()
        #expect(record == (sync == 0 ? nil : ClaudeMCPSyncRecord()))
        try file.dropExpiredAside(on: start + 89 * day)
      }
    }
    #expect(storage.names(folder).sorted() == ["claude-mcp-servers.json", aside])
    #expect(try storage.load(folder.appending(path: aside)) == broken)
    try withDependencies {
      $0.claudePrivateFileStorage = storage
    } operation: {
      try file.dropExpiredAside(on: start + 90 * day)
    }
    #expect(storage.names(folder) == ["claude-mcp-servers.json"])
  }
}

/// The lines in Settings, whole.
extension ClaudeMCPRemovedServersTests {
  private func lines(_ change: (inout ClaudeMCPSyncRecord) -> Void) -> [String] {
    var record = ClaudeMCPSyncRecord(agreed: ["alpha": one, "beta": one, "a b": one])
    for account in [main, work, new] { record.accounts[account.id] = .init() }
    change(&record)
    return ClaudeMCPSyncReport(record: record, removed: .init(), accounts: [main, work, new], keptIn: "file").lines
      .map(\.text)
  }

  @Test func whenThereIsNothingToSaySettingsSaysNothing() {
    #expect(lines { _ in }.isEmpty)
  }

  @Test func settingsNamesWhatIsMissingWhereAndWhatToDoByHand() {
    let one = lines { $0.accounts["work"]?.lastRead["alpha"] = ClaudeMCPMark.nothing }
    #expect(
      one == [
        """
        alpha is missing in Work and stays in the other accounts. To have it there again, open a tab with that \
        account and run this with its settings as JSON, in single quotes, after it:
        claude mcp add-json --scope user alpha
        To remove it everywhere, open a tab with each other account and run:
        claude mcp remove --scope user alpha
        """
      ])
    let two = lines { record in
      for id in ["work", "new"] {
        for name in ["alpha", "beta"] { record.accounts[id]?.lastRead[name] = ClaudeMCPMark.nothing }
      }
    }
    #expect(
      two == [
        """
        alpha and beta are missing in Work and New and stay in the other accounts. To have them there again, open a \
        tab with each of these accounts and run this with the settings of each as JSON, in single quotes, after it:
        claude mcp add-json --scope user alpha
        claude mcp add-json --scope user beta
        To remove them everywhere, open a tab with each other account and run:
        claude mcp remove --scope user alpha
        claude mcp remove --scope user beta
        """
      ])
  }

  @Test func aCommandToCopyIsPlainTextWithTheNameUnchanged() {
    let name = "My--server_1-"
    let record = ClaudeMCPSyncRecord(
      agreed: [name: one], accounts: ["work": .init(lastRead: [name: ClaudeMCPMark.nothing])])
    let report = ClaudeMCPSyncReport(
      record: record, removed: ClaudeMCPRemovedServers(), accounts: [ClaudeMCPBench.main, work], keptIn: "/kept")
    let commands = report.lines.flatMap(\.parts).compactMap { part -> String? in
      if case .toCopy(let command) = part { command } else { nil }
    }
    #expect(
      commands == ["claude mcp add-json --scope user \(name)", "claude mcp remove --scope user \(name)"])
    for command in commands {
      #expect(command.utf8.allSatisfy { (0x20...0x7E).contains($0) })
      #expect(command.utf8.count == command.count)
    }
  }

  @Test func aNameThatIsNoPlainWordStandsInNoCommand() {
    let said = lines { record in
      record.accounts["work"]?.lastRead["a b"] = ClaudeMCPMark.nothing
      record.accounts["work"]?.lastRead["alpha"] = ClaudeMCPMark.nothing
    }
    #expect(said.count == 2)
    #expect(
      said.first == """
        a b is missing in Work and stays in the other accounts. Kage shows no command for it, because claude mcp \
        takes no such name.
        """)
    #expect(said.last?.contains("claude mcp remove --scope user alpha") == true)
  }

  /// Claude Code keeps that name for itself.
  @Test func theNameWorkspaceStandsInNoCommand() {
    let said = lines { record in
      record.agreed["workspace"] = one
      record.accounts["work"]?.lastRead["workspace"] = ClaudeMCPMark.nothing
    }
    #expect(
      said == [
        """
        workspace is missing in Work and stays in the other accounts. Kage shows no command for it, because \
        claude mcp takes no such name.
        """
      ])
  }

  @Test func settingsNamesWhatIsRefusedOwedAndPutBack() {
    let said = lines { record in
      record.accounts["work"]?.writing["alpha"] = .init(goal: "goal")
      record.accounts["new"]?.refused["beta"] = ClaudeMCPMark.of(record.agreed["beta"])
      record.accounts["new"]?.refused["a b"] = ClaudeMCPMark.of(record.agreed["a b"])
      record.putBack = [.init(name: "beta", accountID: "work", date: start)]
    }
    #expect(
      said == [
        "Kage couldn't add alpha to Work yet and tries again at every sync.",
        """
        Claude Code refuses the settings of beta in New. Kage left things as they were there and tries again when \
        the settings change in any account.
        """,
        """
        Kage can't copy a b to New: a name can only have letters, digits, hyphens and underscores, and no hyphen \
        in front.
        """,
        """
        On \(start.formatted(date: .long, time: .omitted)) Kage put beta back into Work from its own record, \
        because no account had it any more.
        """,
      ])
  }

  @Test func settingsNamesWhatWasReplacedAndWhatIsGoneAndUntilWhenItIsKept() {
    var removed = ClaudeMCPRemovedServers()
    removed.keep(one, of: "alpha", replacedIn: work, on: start)
    removed.keep(other, of: "beta", replacedIn: new, on: start)
    removed.keep(other, of: "gamma", replacedIn: work, on: start)
    removed.keep(one, of: "gone", replacedIn: nil, on: start)
    removed.keep(one, of: "back", replacedIn: nil, on: start)
    let record = ClaudeMCPSyncRecord(agreed: ["alpha": one, "beta": one, "back": one])
    let until = (start + 90 * day).formatted(date: .long, time: .omitted)
    #expect(
      ClaudeMCPSyncReport(record: record, removed: removed, accounts: [main, work], keptIn: "file").lines.map(\.text)
        == [
          "gone is in no account any more. The last settings are kept until \(until) in:\nfile",
          """
          On \(start.formatted(date: .long, time: .omitted)) Kage replaced the settings of alpha and gamma in Work. \
          The ones before are kept until \(until) in:
          file
          """,
          """
          On \(start.formatted(date: .long, time: .omitted)) Kage replaced the settings of beta in New. \
          The ones before are kept until \(until) in:
          file
          """,
        ])
  }

  @Test func aServerPutBackFromKagesOwnRecordIsNamedWithTheDay() async throws {
    let bench = try await synced(["x": one], [main])
    bench.disk.servers["main"] = nil
    try await bench.sync([main], now: start + day)
    #expect(bench.commands == ["add x to main"])
    let said = "On \((start + day).formatted(date: .long, time: .omitted)) Kage put x back into Main"
    #expect(try bench.lines([main]).contains { $0.hasPrefix(said) })
    try await bench.sync([main], now: start + 91 * day)
    #expect(try bench.lines([main]).isEmpty)
  }
}

/// A made-up server's settings are nowhere to be found after everything Kage does with them.
extension ClaudeMCPRemovedServersTests {
  private static let work = ClaudeMCPBench.work

  @MainActor @Test(.dependencies) func settingsReachNoLogErrorSettingsLineNotificationSnapshotOrTrialFolder()
    async throws
  {
    let secret = "kagesetting\(UUID().uuidString.prefix(8))"
    let named = "kagename\(UUID().uuidString.prefix(8))"
    let claude = try StandInClaudeShell(words: "claudesays\(UUID().uuidString.prefix(8))")
    defer { claude.cleanUp() }
    func settings(_ command: String) -> JSONValue {
      ["type": "stdio", "command": .string(command), "args": [], "env": [secret: .string(secret)]]
    }
    let refused: JSONValue = ["type": "gopher", "url": .string(secret)]
    let shown = LockIsolated<[String]>([])
    let start = Date()
    let state = ClaudeAccountsFeature.State()
    state.$file.withLock { $0.accounts = [claude.work] }
    let written = try await StandardOutput.written {
      let store = Store(initialState: state) {
        ClaudeAccountsFeature()
      } withDependencies: {
        $0.date = .constant(start)
        $0.shellClient = claude.shell
        $0[ClaudeAccountsClient.self] = claude.client
        $0[SystemNotificationClient.self].send = { title, body, _ in shown.withValue { $0 += [title, body] } }
      }
      @MainActor func sync(_ main: [String: JSONValue], _ answer: StandInClaudeShell.Answer) async throws -> String {
        try claude.write(main, to: .main())
        claude.answer(answer)
        await store.send(.syncMCPServersButtonTapped).finish()
        let lines = store.withState(\.mcpReport.lines).map(\.text)
        let state = store.withState { "\($0.mcpSync)" }
        shown.withValue { $0 += lines + [state] }
        let snapshot = HostSnapshotBuilder.build(
          HostSnapshotBuilder.Inputs(
            repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], zmxPath: nil, cliPath: "/c",
            kageVersion: "1", machineName: "Mini",
            claudeAccounts: HostSnapshotBuilder.claudeAccounts(file: store.withState(\.file), usages: [:]),
            claudeAccountsFile: store.withState(\.file)))
        let json = try HostSnapshotBuilder.encodeJSON(snapshot)
        shown.withValue { $0.append(json) }
        #expect(!json.contains(named))
        return lines.joined(separator: "\n")
      }
      _ = try await sync(["x": settings("/usr/bin/true")], .takes)
      #expect(try claude.servers(claude.work) == ["x": settings("/usr/bin/true")])
      #expect(try await sync(["x": settings("/usr/bin/false")], .takes).contains("replaced the settings of x"))
      #expect(try await sync(["x": refused], .takes).contains("refuses the settings of x"))
      #expect(try await sync([named: refused], .takes).contains("refuses the settings of \(named)"))
      let before = try claude.servers(claude.work)
      try claude.write(["x": refused], to: claude.work)
      #expect(
        try await sync(["x": settings("/bin/date")], .takes).contains("refuses the settings of x"))
      #expect(try claude.servers(claude.work) == ["x": refused])
      try claude.write(before ?? [:], to: claude.work)
      #expect(
        try await sync(["x": settings("/bin/ls")], .accountRefuses("/bin/ls")).contains("refuses the settings of x"))
      #expect(
        try await sync(["x": settings("/bin/cat")], .accountRefuses(nil)).contains("Kage couldn't add x to Work yet"))
      _ = try await sync(["x": settings("/bin/cat")], .breaks)
      #expect(
        store.withState { $0.mcpSync } == .failed("Claude Code couldn't add the MCP server x to Work."))
      _ = try await sync(["x": settings("/bin/cat")], .takes)
      try claude.write([:], to: claude.work)
      #expect(try await sync([:], .takes).contains("in no account any more"))
    }
    #expect(claude.refusals.value >= 5)
    let logged = try await CommandLeavesNoTraceTests.logged(since: start)
    for hidden in [secret, claude.words] {
      #expect(!written.contains(hidden))
      #expect(!logged.contains { $0.contains(hidden) })
      #expect(!shown.value.contains { $0.contains(hidden) })
    }
    #expect(!written.contains(named))
    #expect(!logged.contains { $0.contains(named) })
    #expect(!FileManager.default.fileExists(atPath: ClaudeMCPTrial.parent.path))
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
          stderr: error.replacing("KEY", with: secret), exitCode: 2)
      })
    await withDependencies {
      $0.shellClient = shell
    } operation: {
      do {
        _ = try await ClaudeAccountsClient.liveValue.addMCPServer(Self.work, "x", settings)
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
