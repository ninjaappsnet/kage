import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import GhosttyKit
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Each change of a tab in which reports can get lost reaches the reducer.
@MainActor
struct SubagentWayTests {
  private let surface = UUID()
  private let runtime = ContentRuntime()

  private func makeHost(_ heard: @escaping (UUID) -> Void) -> WorktreeContentHost {
    let paneID = PaneID()
    let tab = TabItem(
      id: TabID(rawValue: surface), title: "Tab",
      content: ContentSnapshot(
        id: ContentID(rawValue: surface), state: .terminal(TerminalContentState(workingDirectory: nil))))
    let layout = PaneLayout(
      tree: SplitTree(view: paneID), panes: [Pane(id: paneID, tabs: [tab], selectedTabID: tab.id)],
      focusedPaneID: paneID)
    let host = WorktreeContentHost(
      worktree: Self.worktree, runtime: runtime, clock: ContinuousClock(), runSetupScript: false)
    host.layout = { layout }
    host.onProgramStatusInterrupted = heard
    return host
  }

  private static let worktree = Worktree(
    id: WorktreeID("/tmp/subagents/wt"), name: "wt", detail: "",
    workingDirectory: URL(filePath: "/tmp/subagents/wt"), repositoryRootURL: URL(filePath: "/tmp/subagents"))

  private func hearFromTheWatcher(_ host: WorktreeContentHost) {
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      host.handleDormantOSCSequence(
        surfaceID: surface, sequence: ZmxOSCSequence(code: 7501, payload: Array("state=done:app=claude-code".utf8)))
    }
  }

  @Test(.dependencies) func aTabThatFallsAsleep() {
    var heard: [UUID] = []
    let host = makeHost { heard.append($0) }
    let content = SleepyContent(id: ContentID(rawValue: surface))
    #expect(runtime.provision(content, at: .fallback))
    host.reconcileContentLifecycle()
    #expect(heard.isEmpty)
    content.hibernate()
    host.reconcileContentLifecycle()
    #expect(heard == [surface])
  }

  @Test(.dependencies) func aTerminalThatIsBuilt() {
    var heard: [UUID] = []
    let host = makeHost { heard.append($0) }
    let view = GhosttySurfaceView(
      id: surface, runtime: GhosttyRuntime(), workingDirectory: nil, initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB)
    defer { view.closeSurface() }
    LayoutSurfaceConduit(host: host, runtime: runtime, handleUnexpectedZmxClose: { _ in })
      .wire(view, contentID: ContentID(rawValue: surface))
    #expect(heard == [surface])
  }

  @Test(.dependencies) func aReportOfTheWatcherThatArrivesOnceTheTerminalIsThere() {
    var heard: [String] = []
    let host = makeHost { _ in heard.append("interrupted") }
    host.onProgramStatus = { heard.append($1.isLate ? "\($1.state.rawValue), late" : $1.state.rawValue) }
    hearFromTheWatcher(host)
    #expect(heard == ["done"])
    #expect(runtime.provision(SleepyContent(id: ContentID(rawValue: surface)), at: .fallback))
    hearFromTheWatcher(host)
    #expect(heard == ["done", "done, late"])
  }

  @Test(.dependencies) func aLateDoneNeverSaysThatNoneRuns() {
    var kage = SubagentKage()
    var lists: [[String?]?] = []
    let host = makeHost { _ in
      kage.send(.programStatusInterrupted(surfaceID: kage.surface))
      lists.append(kage.list)
    }
    host.onProgramStatus = {
      kage.hear($1)
      lists.append(kage.list)
    }
    #expect(runtime.provision(SleepyContent(id: ContentID(rawValue: surface)), at: .fallback))
    hearFromTheWatcher(host)
    #expect(kage.activity == .idle)
    #expect(!lists.isEmpty && lists.allSatisfy { $0 == nil }, "\(lists)")
  }

  @Test(.dependencies) func itReachesTheReducer() async {
    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = .inMemory
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    var events = manager.eventStream().makeAsyncIterator()
    manager.host(for: Self.worktree).onProgramStatusInterrupted?(surface)
    var event = await events.next()
    while let other = event, other != .programStatusInterrupted(surfaceID: surface) { event = await events.next() }

    let store = Store(initialState: AppFeature.State()) { AppFeature() }
    for report in [ProgramStatusReport.claude(.idle), .claude(.working), .subagent("a", "a")] {
      store.send(.terminalEvent(.programStatusReceived(surfaceID: surface, report: report)))
    }
    #expect(store.withState { $0.agentPresence.subagentsBySurface } == [surface: ["a"]])
    if let event { store.send(.terminalEvent(event)) }
    #expect(store.withState { $0.agentPresence.subagentsBySurface } == [:])
  }
}

/// A made-up terminal that can sleep.
@MainActor
private final class SleepyContent: TabContent {
  let id: ContentID
  let kind: ContentKind = .terminal
  private(set) var renderer: NSView?

  init(id: ContentID) { self.id = id }

  nonisolated deinit {}

  func startSession(at geometry: ContentGeometry) { renderer = NSView() }
  func hibernate() { renderer = nil }
  func snapshot() -> ContentSnapshot {
    ContentSnapshot(id: id, state: .terminal(TerminalContentState(workingDirectory: nil)))
  }
}
