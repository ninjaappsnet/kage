import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

extension DeviceGateStartClaudeTests {
  @MainActor
  struct InKage {
    private struct Folder {
      var worktree: Worktree
      var repository: Repository

      init(_ path: String, isMissing: Bool = false) {
        let root = URL(fileURLWithPath: path)
        worktree = Worktree(
          id: WorktreeID(path), name: "main", detail: "", workingDirectory: root, repositoryRootURL: root,
          isMissing: isMissing)
        repository = Repository(
          id: RepositoryID(path), rootURL: root, name: root.lastPathComponent, worktrees: [worktree])
      }

      var id: String { worktree.id.rawValue }
    }

    @MainActor
    private struct Kage {
      let manager: WorktreeTerminalManager
      let store: StoreOf<AppFeature>
      let requests: LockIsolated<[ContentRequest]>
      let environments: LockIsolated<[UUID: [String: String]]>

      func tabs(in folder: Folder) -> [TabID] {
        layout(of: folder)?.panes.flatMap { $0.tabs.map(\.id) } ?? []
      }

      func layout(of folder: Folder) -> PaneLayout? {
        store.withState { $0.terminals.layouts[id: folder.worktree.id]?.layout }
      }
    }

    private static let used = Folder("/tmp/start-claude/used")
    private static let unused = Folder("/tmp/start-claude/unused")
    private static let work = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/start-claude/w")
    private static let personal = ClaudeAccount(
      id: "personal", name: "Personal", configDirectoryPath: "/tmp/start-claude/p")

    private func kage(missing isMissing: Bool = false) -> Kage {
      let requests = LockIsolated<[ContentRequest]>([])
      let environments = LockIsolated<[UUID: [String: String]]>([:])
      let manager = withDependencies {
        $0.settingsFileStorage = .inMemory()
        $0.defaultAppStorage = .inMemory
        $0.zmxClient = .noop
      } operation: {
        WorktreeTerminalManager(runtime: GhosttyRuntime())
      }
      let unused = Folder(Self.unused.id, isMissing: isMissing)
      let store = Store(
        initialState: AppFeature.State(
          repositories: RepositoriesFeature.State(reconciledRepositories: [Self.used.repository, unused.repository]),
          settings: SettingsFeature.State())
      ) {
        AppFeature()
      } withDependencies: {
        $0.uuid = .incrementing
        $0.contentRuntime = ContentRuntime()
        $0[LayoutContentFactory.self] = LayoutContentFactory { [weak manager] request in
          requests.withValue { $0.append(request) }
          let worktree = manager?.hostIfExists(for: request.worktreeID)?.worktree
          let variables = ClaudeAccountEnvironment.variables(request: request, worktree: worktree)
          environments.withValue { $0[request.tabID.rawValue] = variables }
          return InertTabContent(id: request.contentID, state: request.content)
        }
        $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
      }
      manager.appStore = store
      store.withState { state in
        state.claudeAccounts.$file.withLock { file in
          file = ClaudeAccountsFile()
          file.accounts = [Self.work, Self.personal]
          file.repositoryAccountIDs = [Self.used.id: "work"]
        }
      }
      return Kage(manager: manager, store: store, requests: requests, environments: environments)
    }

    private func openAtTheMac(_ kage: Kage, input: String? = nil, focusing: Bool = true) async -> UUID {
      let id = UUID()
      kage.manager.handleCommand(
        input.map {
          .createTabWithInput(
            Self.used.worktree, input: $0, runSetupScriptIfNew: false, id: id, focusing: focusing)
        } ?? .createTab(Self.used.worktree, runSetupScriptIfNew: false, id: id, focusing: focusing))
      for _ in 0..<1000 where !kage.tabs(in: Self.used).contains(TabID(rawValue: id)) { await Task.yield() }
      return id
    }

    private func ask(
      _ kage: Kage, _ query: String, _ params: [String: String],
      clock: any Clock<Duration> = ImmediateClock()
    ) async throws -> [String: Any] {
      var descriptors: [Int32] = [0, 0]
      try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0)
      var noSignal: Int32 = 1
      for descriptor in descriptors {
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
      }
      defer { close(descriptors[1]) }
      withDependencies {
        $0.continuousClock = clock
      } operation: {
        HostQueryRuntime.respond(
          resource: query, params: params, clientFD: descriptors[0], terminalManager: kage.manager, store: kage.store)
      }
      let reply = await Self.reply(from: descriptors[1])
      return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    private static func reply(from descriptor: Int32) async -> Data {
      var timeout = timeval(tv_sec: 60, tv_usec: 0)
      setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
      return await withCheckedContinuation { continuation in
        Thread {
          var data = Data()
          var buffer = [UInt8](repeating: 0, count: 65536)
          while case let count = read(descriptor, &buffer, buffer.count), count > 0 { data += buffer[0..<count] }
          continuation.resume(returning: data)
        }.start()
      }
    }

    private func start(
      _ kage: Kage, in folder: Folder, _ id: UUID, account: String = "work",
      clock: any Clock<Duration> = ImmediateClock()
    ) async throws -> String? {
      let reply = try await ask(
        kage, "host-claude-tab",
        ["action": "open", "worktreeID": folder.id, "tabID": id.uuidString, "accountID": account], clock: clock)
      guard reply["ok"] as? Bool == true else { return "refused: \(reply["error"] as? String ?? "")" }
      return (reply["data"] as? [[String: String]])?.first?["tab"]
    }

    private func assertNothingElseMoved(
      _ kage: Kage, since before: (selection: SidebarSelection?, used: PaneLayout?)
    ) {
      #expect(kage.store.withState { $0.repositories.selection } == before.selection)
      #expect(kage.store.withState { $0.alert } == nil)
      let now = kage.layout(of: Self.used)
      #expect(now?.focusedPaneID == before.used?.focusedPaneID)
      #expect(now?.panes.map(\.selectedTabID) == before.used?.panes.map(\.selectedTabID))
    }

    private func before(_ kage: Kage) -> (selection: SidebarSelection?, used: PaneLayout?) {
      (kage.store.withState { $0.repositories.selection }, kage.layout(of: Self.used))
    }

    @Test(.dependencies) func aTabWithClaudeOpensInThatFolderBehindWhatIsOnTheMacsScreen() async throws {
      let kage = kage()
      let first = await openAtTheMac(kage)
      let before = before(kage)
      let (behind, alone) = (UUID(), UUID())
      #expect(try await start(kage, in: Self.used, behind) == "open")
      #expect(try await start(kage, in: Self.unused, alone) == "open")
      assertNothingElseMoved(kage, since: before)
      #expect(kage.tabs(in: Self.used) == [first, behind].map(TabID.init(rawValue:)))
      #expect(kage.tabs(in: Self.unused) == [TabID(rawValue: alone)])
      for (id, folder) in [(behind, Self.used), (alone, Self.unused)] {
        let request = try #require(kage.requests.value.first { $0.tabID.rawValue == id })
        guard case .terminal(let terminal) = request.content else {
          Issue.record("not a terminal")
          return
        }
        #expect(terminal.launch?.initialInput == "claude\n")
        #expect(terminal.workingDirectory == folder.id, "it starts where the shell of the tab in front went")
      }
    }

    @Test(.dependencies) func itGetsTheAccountThatWasNamedWhateverTheTabInFrontHas() async throws {
      let kage = kage()
      let front = await openAtTheMac(kage)
      ClaudeSurfaceAccounts.byContentID[front] = "personal"
      let ids = [UUID(), UUID(), UUID()]
      for (id, account) in zip(ids, ["work", "personal", ClaudeAccount.mainID]) {
        #expect(try await start(kage, in: Self.used, id, account: account) == "open")
      }
      let folders = ids.map { kage.environments.value[$0]?[ClaudeAccount.configDirectoryVariable] }
      #expect(folders == [Self.work.configDirectoryPath, Self.personal.configDirectoryPath, nil])
    }

    @Test(.dependencies) func butForItsFolderItIsTheSameTabAsOneOpenedWithClaudeAtTheMac() async throws {
      let kage = kage()
      _ = await openAtTheMac(kage)
      let atTheMac = await openAtTheMac(kage, input: "claude", focusing: false)
      let fromTheDevice = UUID()
      #expect(try await start(kage, in: Self.used, fromTheDevice) == "open")
      let requests = [atTheMac, fromTheDevice].map { id in
        kage.requests.value.first { $0.tabID.rawValue == id }.map { request in
          var request = request
          (request.tabID, request.contentID) = (TabID(rawValue: UUID(0)), ContentID(rawValue: UUID(0)))
          if case .terminal(let terminal) = request.content {
            request.content = .terminal(TerminalContentState(workingDirectory: nil, launch: terminal.launch))
          }
          return request
        }
      }
      #expect(requests[0] != nil && requests[0] == requests[1])
    }

    @Test(.dependencies) func oneIdOpensOneTabAlsoWhileTheFirstRequestStillWaits() async throws {
      let kage = kage()
      _ = await openAtTheMac(kage)
      let id = UUID()
      let clock = TestClock()
      async let first = start(kage, in: Self.used, id, clock: clock)
      for _ in 0..<1000 where !kage.tabs(in: Self.used).contains(TabID(rawValue: id)) { await Task.yield() }
      async let second = start(kage, in: Self.used, id, clock: clock)
      for _ in 0..<100 { await clock.advance(by: .milliseconds(100)) }
      let answers = try await [first, second]
      #expect(answers == ["open", "open"])
      #expect(try await start(kage, in: Self.used, id) == "open")
      #expect(kage.tabs(in: Self.used).count { $0.rawValue == id } == 1)
      #expect(kage.requests.value.count { $0.tabID.rawValue == id } == 1)
      #expect(kage.store.withState { $0.alert } == nil)
    }

    @Test(.dependencies) func anIdWhoseTabWasClosedOpensNoOther() async throws {
      let kage = kage()
      let first = await openAtTheMac(kage)
      let id = UUID()
      #expect(try await start(kage, in: Self.used, id) == "open")
      kage.manager.handleCommand(.destroyTab(Self.used.worktree, tabID: TabID(rawValue: id), focusing: false))
      for _ in 0..<1000 where kage.tabs(in: Self.used).count > 1 { await Task.yield() }
      #expect(try await start(kage, in: Self.used, id) == "closed")
      #expect(kage.tabs(in: Self.used) == [TabID(rawValue: first)])
    }

    @Test(.dependencies) func aTabOfAnEarlierRunWithThatIdCountsAsOpen() async throws {
      let kage = kage()
      let restored = await openAtTheMac(kage)
      #expect(try await start(kage, in: Self.used, restored) == "open")
      #expect(kage.tabs(in: Self.used) == [TabID(rawValue: restored)])
    }

    @Test(.dependencies) func anAccountThatIsGoneIsRefusedAndLeavesTheIdFree() async throws {
      let kage = kage()
      _ = await openAtTheMac(kage)
      let id = UUID()
      #expect(try await start(kage, in: Self.used, id, account: "gone")?.hasPrefix("refused: ") == true)
      #expect(kage.tabs(in: Self.used).count == 1)
      #expect(kage.store.withState { $0.claudeAccounts.file.tabAccountIDs[id.uuidString] } == nil)
      #expect(kage.store.withState { $0.alert } == nil)
      #expect(try await start(kage, in: Self.used, id) == "open")
    }

    @Test(.dependencies) func aFolderThatIsGoneOrUnknownIsRefused() async throws {
      let kage = kage(missing: true)
      for folder in [Self.unused, Folder("/tmp/start-claude/unknown")] {
        let id = UUID()
        #expect(try await start(kage, in: folder, id)?.hasPrefix("refused: ") == true)
        #expect(kage.requests.value.isEmpty && kage.tabs(in: folder).isEmpty)
        #expect(kage.store.withState { $0.claudeAccounts.file.tabAccountIDs.isEmpty })
      }
      #expect(kage.store.withState { $0.alert } == nil)
    }

    @Test(.dependencies) func theSnapshotNamesTheProjectsAccountElseTheDefaultNotTheOneInFront() async throws {
      let kage = kage()
      ClaudeSurfaceAccounts.byContentID[await openAtTheMac(kage)] = "personal"
      func accounts() async throws -> [String: String] {
        let reply = try await ask(kage, "host-snapshot", [:])
        let json = try #require((reply["data"] as? [[String: String]])?.first?["json"])
        let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let worktrees = (snapshot["repositories"] as? [[String: Any]] ?? [])
          .flatMap { $0["worktrees"] as? [[String: Any]] ?? [] }
        return worktrees.reduce(into: [:]) { accounts, worktree in
          guard let id = worktree["id"] as? String else { return }
          accounts[id] = worktree["newTabClaudeAccountID"] as? String
        }
      }
      #expect(try await accounts() == [Self.used.id: "work", Self.unused.id: ClaudeAccount.mainID])
      kage.store.withState { $0.claudeAccounts.$file.withLock { $0.defaultAccountID = "personal" } }
      #expect(try await accounts() == [Self.used.id: "work", Self.unused.id: "personal"])
    }
  }
}
