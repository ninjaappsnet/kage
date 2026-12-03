import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

// MARK: - The host's `host-tab` request.

struct HostTabRequestTests {
  private let tabID = UUID(7)

  @Test func aStartAndACloseNameTheWorktreeAsTheCLIEncodesIt() {
    #expect(
      HostTabRequest.parse(["action": "start", "worktreeID": "%2Ftmp%2Frepo%2Ffeature", "tabID": tabID.uuidString])
        == .success(.start(worktreeID: "/tmp/repo/feature", tabID: tabID)))
    #expect(
      HostTabRequest.parse(["action": "close", "worktreeID": "%2Ftmp%2Frepo", "tabID": tabID.uuidString])
        == .success(.close(worktreeID: "/tmp/repo", tabID: tabID)))
  }

  @Test func malformedRequestsAreRefusedWithAReason() {
    #expect(HostTabRequest.parse(["action": "start", "tabID": tabID.uuidString]) == .failure(.missing("worktreeID")))
    #expect(HostTabRequest.parse(["action": "close", "worktreeID": "/tmp/r"]) == .failure(.missing("tabID")))
    #expect(
      HostTabRequest.parse(["action": "close", "worktreeID": "/tmp/r", "tabID": "nope"])
        == .failure(.invalidTabID("nope")))
    #expect(HostTabRequest.parse(["action": "fly"]) == .failure(.unknownAction("fly")))
    #expect(HostTabRequest.parse([:]) == .failure(.unknownAction("")))
  }

  @Test func startingWakesOnlyATabWhoseSessionDoesNotExist() {
    let start = HostTabRequest.start(worktreeID: "/tmp/r", tabID: tabID)
    #expect(start.effect(isSessionRunning: false) == .wake(TabID(rawValue: tabID)))
    #expect(start.effect(isSessionRunning: true) == nil)
  }

  @Test func closingDestroysTheTabWhetherOrNotItsSessionRuns() {
    let close = HostTabRequest.close(worktreeID: "/tmp/r", tabID: tabID)
    #expect(close.effect(isSessionRunning: false) == .destroy(TabID(rawValue: tabID)))
    #expect(close.effect(isSessionRunning: true) == .destroy(TabID(rawValue: tabID)))
  }

  @Test func theSessionSocketIsWhereZmxKeepsIt() {
    let surface = UUID(1)
    #expect(
      HostTabSessions.socketPath(surfaceID: surface, env: ["ZMX_DIR": "/tmp/zmx-test"])
        == "/tmp/zmx-test/" + ZmxSessionID.make(surfaceID: surface))
  }

  @Test func aSessionIsRunningOnlyWhileItsSocketExists() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "kage-zmx-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let env = ["ZMX_DIR": directory.path(percentEncoded: false)]
    let surface = UUID(2)
    #expect(HostTabSessions.isRunning(surfaceID: surface, env: env) == false)
    FileManager.default.createFile(atPath: HostTabSessions.socketPath(surfaceID: surface, env: env), contents: nil)
    #expect(HostTabSessions.isRunning(surfaceID: surface, env: env))
  }
}

// MARK: - Applying a request to the host's terminals.

extension HostTabRequestTests {
  @MainActor
  struct OnTheHost {
    private let worktree = Worktree(
      id: WorktreeID("/tmp/repo/wt-host-tab"),
      name: "wt-host-tab",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-host-tab"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )

    private struct Harness {
      let manager: WorktreeTerminalManager
      let store: StoreOf<AppFeature>
      let runtime: ContentRuntime
      let killed: LockIsolated<[ContentID]>
      let first: TabID
      let second: TabID

      func layout(_ worktreeID: Worktree.ID) -> LayoutFeature.State? {
        store.withState { $0.terminals.layouts[id: worktreeID] }
      }
    }

    private func harnessWithTwoTabsFirstSelected() async -> Harness {
      let runtime = ContentRuntime()
      let killed = LockIsolated<[ContentID]>([])
      let manager = withDependencies {
        $0.settingsFileStorage = .inMemory()
        $0.defaultAppStorage = .inMemory
        $0.zmxClient = .noop
      } operation: {
        WorktreeTerminalManager(runtime: GhosttyRuntime())
      }
      let repository = Repository(
        id: RepositoryID("/tmp/repo"),
        rootURL: URL(fileURLWithPath: "/tmp/repo"),
        name: "repo",
        worktrees: IdentifiedArray(uniqueElements: [worktree])
      )
      let store = Store(
        initialState: AppFeature.State(
          repositories: RepositoriesFeature.State(reconciledRepositories: [repository]),
          settings: SettingsFeature.State()
        )
      ) {
        AppFeature()
      } withDependencies: {
        $0.uuid = .incrementing
        $0.contentRuntime = runtime
        $0[LayoutContentFactory.self] = LayoutContentFactory { request in
          InertTabContent(id: request.contentID, state: request.content)
        }
        $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { content, _ in
          killed.withValue { $0.append(content) }
        })
      }
      manager.appStore = store
      var events = manager.eventStream().makeAsyncIterator()
      let first = UUID()
      let second = UUID()
      for id in [first, second] {
        manager.handleCommand(.createTab(worktree, runSetupScriptIfNew: false, id: id, focusing: false))
        while let event = await events.next() {
          if case .surfaceCreated = event { break }
        }
      }
      return Harness(
        manager: manager, store: store, runtime: runtime, killed: killed,
        first: TabID(rawValue: first), second: TabID(rawValue: second))
    }

    private static func readReplyOnADedicatedThread(from descriptor: Int32) async -> Data {
      var timeout = timeval(tv_sec: 60, tv_usec: 0)
      setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
      return await withCheckedContinuation { continuation in
        Thread {
          var data = Data()
          var buffer = [UInt8](repeating: 0, count: 4096)
          while case let count = read(descriptor, &buffer, buffer.count), count > 0 {
            data.append(contentsOf: buffer[0..<count])
          }
          continuation.resume(returning: data)
        }.start()
      }
    }

    private func askThroughTheSocketDispatch(
      _ params: [String: String], _ harness: Harness, clock: ImmediateClock<Duration> = ImmediateClock()
    ) async throws -> [String: Any] {
      var fds: [Int32] = [0, 0]
      #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
      var noSignal: Int32 = 1
      for descriptor in fds {
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
      }
      defer { close(fds[1]) }
      withDependencies {
        $0.continuousClock = clock
      } operation: {
        HostQueryRuntime.respond(
          resource: HostTabRequest.resource, params: params,
          clientFD: fds[0], terminalManager: harness.manager, store: harness.store)
      }
      let reply = await Self.readReplyOnADedicatedThread(from: fds[1])
      return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    private func harnessWithSecondTabInAnUnfocusedSplit() async throws -> (harness: Harness, focused: PaneID) {
      let harness = await harnessWithTwoTabsFirstSelected()
      let third = TabID(rawValue: UUID())
      harness.manager.handleCommand(
        .createTab(worktree, runSetupScriptIfNew: false, id: third.rawValue, focusing: false))
      for _ in 0..<1000 where harness.layout(worktree.id)?.layout.pane(containingTab: third) == nil {
        await Task.yield()
      }
      let focused = try #require(harness.layout(worktree.id)?.layout.focusedPaneID)
      harness.manager.sendLayout(
        worktree.id, .moveTabToSplit(id: harness.second, anchor: focused, direction: .right, select: false))
      let other = try #require(harness.layout(worktree.id)?.layout.pane(containingTab: harness.second)?.id)
      harness.manager.sendLayout(worktree.id, .moveTab(id: third, toPane: other, index: 1))
      harness.manager.sendLayout(worktree.id, .focusPane(.pane(focused)))
      let layout = try #require(harness.layout(worktree.id)?.layout)
      #expect(other != focused)
      #expect(layout.focusedPaneID == focused)
      #expect(layout.pane(containingTab: third)?.id == other)
      return (harness, focused)
    }

    private func contentID(of tabID: TabID, in harness: Harness) -> ContentID? {
      harness.layout(worktree.id)?.layout.pane(containingTab: tabID)?.tabs[id: tabID]?.content.id
    }

    @Test(.dependencies) func startingARestoredTabProvisionsItWithoutTouchingSelectionOrFocus() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let before = try #require(harness.layout(worktree.id))
      #expect(before.layout.pane(containingTab: harness.second)?.selectedTabID == harness.first)
      let content = try #require(contentID(of: harness.second, in: harness))
      harness.runtime.remove(content, tombstone: false)
      #expect(harness.runtime.content(for: content) == nil)
      let selectionBefore = harness.store.withState { $0.repositories.selection }

      let result = HostTabRuntime.apply(
        .start(worktreeID: worktree.id.rawValue, tabID: harness.second.rawValue),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in false })

      #expect(result == nil)
      #expect(harness.runtime.content(for: content) != nil)
      let after = try #require(harness.layout(worktree.id))
      #expect(after.layout.focusedPaneID == before.layout.focusedPaneID)
      #expect(after.layout.pane(containingTab: harness.second)?.selectedTabID == harness.first)
      #expect(harness.store.withState { $0.repositories.selection } == selectionBefore)
    }

    @Test(.dependencies) func startingATabWhoseSessionRunsLeavesItAlone() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let content = try #require(contentID(of: harness.first, in: harness))
      harness.runtime.remove(content, tombstone: false)
      let result = HostTabRuntime.apply(
        .start(worktreeID: worktree.id.rawValue, tabID: harness.first.rawValue),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in true })
      #expect(result == nil)
      #expect(harness.runtime.content(for: content) == nil)
    }

    @Test(.dependencies) func closingATabRemovesItWithNoAlertAndKeepsTheSelectedTab() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let content = try #require(contentID(of: harness.first, in: harness))
      let result = HostTabRuntime.apply(
        .close(worktreeID: worktree.id.rawValue, tabID: harness.first.rawValue),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in true })
      #expect(result == nil)
      let after = try #require(harness.layout(worktree.id))
      #expect(after.layout.pane(containingTab: harness.first) == nil)
      #expect(after.layout.pane(containingTab: harness.second)?.selectedTabID == harness.second)
      #expect(after.alert == nil)
      for _ in 0..<1000 where harness.killed.value.isEmpty {
        await Task.yield()
      }
      #expect(harness.killed.value == [content])
    }

    @Test(.dependencies) func closingATabInAnotherPaneLeavesFocusWhereItWas() async throws {
      let (harness, focused) = try await harnessWithSecondTabInAnUnfocusedSplit()
      let selectionBefore = harness.store.withState { $0.repositories.selection }

      let result = HostTabRuntime.apply(
        .close(worktreeID: worktree.id.rawValue, tabID: harness.second.rawValue),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in true })

      #expect(result == nil)
      let after = try #require(harness.layout(worktree.id))
      #expect(after.layout.pane(containingTab: harness.second) == nil)
      #expect(after.layout.focusedPaneID == focused)
      #expect(after.layout.pane(containingTab: harness.first)?.selectedTabID == harness.first)
      #expect(harness.store.withState { $0.repositories.selection } == selectionBefore)
    }

    @Test(.dependencies) func aStartOverTheSocketWaitsForTheSessionAndLeavesTheScreenAlone() async throws {
      let (harness, focused) = try await harnessWithSecondTabInAnUnfocusedSplit()
      let content = try #require(contentID(of: harness.second, in: harness))
      harness.runtime.remove(content, tombstone: false)
      let selectionBefore = harness.store.withState { $0.repositories.selection }
      let clock = ImmediateClock()
      let startedAt = clock.now

      let json = try await askThroughTheSocketDispatch(
        ["action": "start", "worktreeID": worktree.id.rawValue, "tabID": harness.second.rawValue.uuidString],
        harness, clock: clock)

      #expect(json["ok"] as? Bool == false)
      #expect(json["error"] as? String == HostTabRequest.Failure.didNotStart.message)
      #expect(harness.runtime.content(for: content) != nil)
      #expect(startedAt.duration(to: clock.now) == HostTabRuntime.sessionWait)
      let after = try #require(harness.layout(worktree.id))
      #expect(after.layout.focusedPaneID == focused)
      #expect(after.layout.pane(containingTab: harness.first)?.selectedTabID == harness.first)
      #expect(harness.store.withState { $0.repositories.selection } == selectionBefore)
    }

    @Test(.dependencies) func aStartOverTheSocketForATabTheHostDoesNotHaveIsRefused() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let unknown = UUID()
      let json = try await askThroughTheSocketDispatch(
        ["action": "start", "worktreeID": worktree.id.rawValue, "tabID": unknown.uuidString], harness)
      #expect(json["ok"] as? Bool == false)
      #expect(json["error"] as? String == HostTabRequest.Failure.tabNotFound(unknown.uuidString).message)
    }

    @Test(.dependencies) func startingAsksAboutTheSessionOfTheTabsCurrentContent() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      harness.manager.sendLayout(
        worktree.id,
        .replaceTabContent(id: harness.second, content: .terminal(TerminalContentState(workingDirectory: nil))))
      let replaced = try #require(contentID(of: harness.second, in: harness))
      #expect(replaced.rawValue != harness.second.rawValue)
      let asked = LockIsolated<[UUID]>([])
      let result = HostTabRuntime.apply(
        .start(worktreeID: worktree.id.rawValue, tabID: harness.second.rawValue),
        worktree: worktree, terminalManager: harness.manager,
        isSessionRunning: { id in
          asked.withValue { $0.append(id) }
          return true
        })
      #expect(result == nil)
      #expect(asked.value == [replaced.rawValue])
    }

    @Test(.dependencies) func aCloseSentOverTheSocketClosesTheTabAndAnswersOK() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let json = try await askThroughTheSocketDispatch(
        ["action": "close", "worktreeID": worktree.id.rawValue, "tabID": harness.first.rawValue.uuidString], harness)
      #expect(json["ok"] as? Bool == true)
      #expect(harness.layout(worktree.id)?.layout.pane(containingTab: harness.first) == nil)
    }

    @Test(.dependencies) func aRequestForAWorktreeTheHostDoesNotHaveIsRefusedOverTheSocket() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let unknown = "/tmp/repo/wt-elsewhere"
      let json = try await askThroughTheSocketDispatch(
        ["action": "close", "worktreeID": unknown, "tabID": harness.first.rawValue.uuidString], harness)
      #expect(json["ok"] as? Bool == false)
      #expect(json["error"] as? String == HostTabRequest.Failure.worktreeNotFound(unknown).message)
      #expect(harness.layout(worktree.id)?.layout.pane(containingTab: harness.first) != nil)
    }

    @Test(.dependencies) func aStartWakesTheTabAndIsRefusedWhenItsSessionNeverAppears() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      let content = try #require(contentID(of: harness.second, in: harness))
      harness.runtime.remove(content, tombstone: false)
      let failure = await HostTabRuntime.handle(
        .start(worktreeID: worktree.id.rawValue, tabID: harness.second.rawValue),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in false },
        clock: ImmediateClock())
      #expect(failure == .didNotStart)
      #expect(harness.runtime.content(for: content) != nil)
    }

    @Test(.dependencies) func aStartIsAnsweredOnceTheWokenTabsSessionExists() async throws {
      let harness = await harnessWithTwoTabsFirstSelected()
      harness.manager.sendLayout(
        worktree.id,
        .replaceTabContent(id: harness.second, content: .terminal(TerminalContentState(workingDirectory: nil))))
      let content = try #require(contentID(of: harness.second, in: harness))
      #expect(content.rawValue != harness.second.rawValue)
      harness.runtime.remove(content, tombstone: false)
      let asked = LockIsolated<[UUID]>([])
      let failure = await HostTabRuntime.handle(
        .start(worktreeID: worktree.id.rawValue, tabID: harness.second.rawValue),
        worktree: worktree, terminalManager: harness.manager,
        isSessionRunning: { id in
          asked.withValue {
            $0.append(id)
            return $0.count > 2
          }
        }, clock: ImmediateClock())
      #expect(failure == nil)
      #expect(harness.runtime.content(for: content) != nil)
      #expect(asked.value == Array(repeating: content.rawValue, count: 3))
    }

    @Test(.dependencies) func aTabTheHostDoesNotHaveIsRefused() async {
      let harness = await harnessWithTwoTabsFirstSelected()
      let missing = UUID()
      let result = HostTabRuntime.apply(
        .start(worktreeID: worktree.id.rawValue, tabID: missing),
        worktree: worktree, terminalManager: harness.manager, isSessionRunning: { _ in false })
      #expect(result == .tabNotFound(missing.uuidString))
    }
  }
}

// MARK: - Answering a start only once its session exists.

extension HostTabRequestTests {
  struct SessionWait {
    @Test func aStartIsAnsweredOnceItsSessionAppears() async {
      let checks = LockIsolated(0)
      let started = await HostTabRuntime.awaitSession(
        isRunning: {
          checks.withValue {
            $0 += 1
            return $0 >= 4
          }
        }, clock: ImmediateClock())
      #expect(started)
      #expect(checks.value == 4)
    }

    @Test func aSessionThatNeverAppearsIsReportedAsNotStartedAfterFiveSeconds() async {
      let checks = LockIsolated(0)
      let clock = ImmediateClock()
      let startedAt = clock.now
      let started = await HostTabRuntime.awaitSession(
        isRunning: {
          checks.withValue { $0 += 1 }
          return false
        }, clock: clock)
      #expect(started == false)
      #expect(HostTabRuntime.sessionWait == .seconds(5))
      #expect(startedAt.duration(to: clock.now) == HostTabRuntime.sessionWait)
      #expect(checks.value == Int(HostTabRuntime.sessionWait / HostTabRuntime.sessionPoll) + 1)
    }

    @Test func itsRefusalSaysTheTabDidNotStart() {
      #expect(HostTabRequest.Failure.didNotStart.message == "The tab's session didn't start.")
    }
  }
}

// MARK: - Gathering each tab's session state for the snapshot.

extension HostTabRequestTests {
  @MainActor
  struct SnapshotGathering {
    @Test func eachTabAsksAboutTheSessionOfItsContentNotOfTheTab() {
      let paneID = PaneID()
      let running = TabItem(
        id: TabID(rawValue: UUID()), title: "Running",
        content: ContentSnapshot(id: ContentID(), state: .terminal(TerminalContentState(workingDirectory: nil))))
      let restored = TabItem(
        id: TabID(rawValue: UUID()), title: "Restored",
        content: ContentSnapshot(id: ContentID(), state: .terminal(TerminalContentState(workingDirectory: nil))))
      let layout = PaneLayout(
        tree: SplitTree(view: paneID),
        panes: [Pane(id: paneID, tabs: [running, restored], selectedTabID: running.id)],
        focusedPaneID: paneID
      )
      let inputs = HostSnapshotRuntime.tabInputs(
        layout: layout, runtime: ContentRuntime(),
        isSessionRunning: { $0 == running.content.id.rawValue })
      #expect(inputs.map(\.isSessionRunning) == [true, false])
    }

    @Test func byDefaultATabIsRunningOnlyWhenZmxHasASocketForItsContent() {
      let paneID = PaneID()
      let tabs = (0..<2).map { index in
        TabItem(
          id: TabID(rawValue: UUID()), title: "Tab \(index)",
          content: ContentSnapshot(id: ContentID(), state: .terminal(TerminalContentState(workingDirectory: nil))))
      }
      let layout = PaneLayout(
        tree: SplitTree(view: paneID),
        panes: [Pane(id: paneID, tabs: IdentifiedArray(uniqueElements: tabs), selectedTabID: tabs[0].id)],
        focusedPaneID: paneID
      )
      let inputs = HostSnapshotRuntime.tabInputs(layout: layout, runtime: ContentRuntime())
      #expect(inputs.map(\.isSessionRunning) == [false, false])
    }
  }
}

// MARK: - The host CLI (`kage host tab`).

extension HostTabRequestTests {
  /// The CLI is a separate product with no test target, so it runs against a stub socket server.
  @MainActor
  @Suite(.serialized)
  struct CLI {
    private struct Recorded: Sendable {
      var queries: [(String, [String: String])] = []
    }

    private struct Run {
      let standardError: String
      let exitCode: Int32
    }

    @Test(.timeLimit(.minutes(3)))
    func startAndCloseSendTheHostTabQuery() async throws {
      let tabID = UUID().uuidString
      for action in ["start", "close"] {
        let (run, recorded) = try await Self.runCLI(["host", "tab", action, "-w", "%2Ftmp%2Frepo", "--tab", tabID])
        #expect(run.exitCode == 0, "CLI failed: \(run.standardError)")
        #expect(recorded.queries.map(\.0) == ["host-tab"])
        #expect(recorded.queries.first?.1 == ["action": action, "worktreeID": "%2Ftmp%2Frepo", "tabID": tabID])
      }
    }

    @Test(.timeLimit(.minutes(3)))
    func theHostsRefusalIsReported() async throws {
      let (run, _) = try await Self.runCLI(
        ["host", "tab", "close", "-w", "%2Ftmp%2Frepo", "--tab", UUID().uuidString], refusal: "Tab not found: x")
      #expect(run.exitCode != 0)
      #expect(run.standardError.contains("Tab not found: x"))
    }

    private static func runCLI(_ arguments: [String], refusal: String? = nil) async throws -> (Run, Recorded) {
      let directory = "/tmp/supacode-cli-\(UUID().uuidString)"
      let socketPath = "\(directory)/pid-1"
      let server = AgentHookSocketServer(socketPathOverride: socketPath)
      defer {
        server.shutdown()
        try? FileManager.default.removeItem(atPath: directory)
      }
      try #require(server.socketPath == socketPath)
      let recorded = LockIsolated(Recorded())
      server.onQuery = { name, params, clientFD in
        recorded.withValue { $0.queries.append((name, params)) }
        if let refusal {
          AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: refusal)
        } else {
          AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [])
        }
      }
      let bundled = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
      let process = Process()
      let error = Pipe()
      process.executableURL = bundled
      process.arguments = arguments + ["--timeout", "30"]
      process.environment = ProcessInfo.processInfo.environment.merging(["SUPACODE_SOCKET_PATH": socketPath]) {
        _, new in new
      }
      process.standardOutput = FileHandle.nullDevice
      process.standardError = error
      try await process.runToExit()
      let run = Run(
        standardError: String(bytes: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
        exitCode: process.terminationStatus
      )
      return (run, recorded.value)
    }
  }
}
