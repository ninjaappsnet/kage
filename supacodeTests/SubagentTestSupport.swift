import Clocks
import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import GhosttyKit
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

/// A made-up Kage with one tab, from the tab's reports to what it answers on its socket.
@MainActor
final class SubagentMac {
  static let worktree = Worktree(
    id: WorktreeID("/tmp/subagents/repo"), name: "main", detail: "",
    workingDirectory: URL(filePath: "/tmp/subagents/repo"), repositoryRootURL: URL(filePath: "/tmp/subagents/repo"))

  let surface = UUID()
  let settings = UserDefaults.inMemory
  let captured = LockIsolated<[String]>([])
  let clock = TestClock()
  let manager: WorktreeTerminalManager
  let store: StoreOf<AppFeature>
  private var waiting: [TerminalClient.Event] = []

  init(eventBufferCap: Int = WorktreeTerminalManager.defaultEventBufferCap) async {
    let analytics = AnalyticsClient(
      capture: { [captured] event, properties in
        let words = "\(event) \(properties ?? [:])"
        captured.withValue { $0.append(words) }
      },
      identify: { [captured] id in captured.withValue { $0.append(id) } })
    let (settings, clock) = (settings, clock)
    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = settings
      $0.zmxClient = .noop
      $0.analyticsClient = analytics
      $0.continuousClock = clock
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime(), eventBufferCap: eventBufferCap)
    }
    self.manager = manager
    let repository = Repository(
      id: RepositoryID("/tmp/subagents/repo"), rootURL: URL(filePath: "/tmp/subagents/repo"), name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [Self.worktree]))
    store = Store(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(reconciledRepositories: [repository]),
        settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.contentRuntime = ContentRuntime()
      $0.terminalClient.saveLayoutsWithAgents = { manager.saveAllLayoutSnapshots(agentsBySurface: $0) }
      $0.analyticsClient = analytics
      $0.continuousClock = clock
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        InertTabContent(id: request.contentID, state: request.content)
      }
    }
    manager.appStore = store
    let events = manager.eventStream()
    Task { [weak self] in
      for await event in events { self?.waiting.append(event) }
    }
    manager.handleCommand(.createTab(Self.worktree, runSetupScriptIfNew: false, id: surface, focusing: false))
    while !waiting.contains(where: { if case .surfaceCreated = $0 { true } else { false } }) { await Task.yield() }
  }

  nonisolated deinit {}

  /// The tab's program says it, as its terminal hands it on.
  func say(_ reports: ProgramStatusReport...) {
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      let host = manager.host(for: Self.worktree)
      host.registerSurfaceState(for: surface)
      for report in reports { host.handleProgramStatus(surfaceID: surface, report: report) }
    }
  }

  /// Where Kage reads a report: in a tab's terminal, or in the watcher of a sleeping one.
  nonisolated enum Way: CaseIterable, Sendable {
    case terminal
    case watcher
  }

  /// The tab's program says it, as Kage reads it off the tab.
  func say(_ report: ProgramStatusReport, on way: Way) {
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      let host = manager.host(for: Self.worktree)
      host.registerSurfaceState(for: surface)
      switch way {
      case .terminal:
        let bridge = GhosttySurfaceBridge()
        bridge.onProgramStatus = { [surface] in host.handleProgramStatus(surfaceID: surface, report: $0) }
        report.arrives(at: bridge)
      case .watcher:
        host.handleDormantOSCSequence(
          surfaceID: surface, sequence: ZmxOSCSequence(code: 7501, payload: Array(report.body.utf8)))
      }
    }
  }

  /// Kage's reducer hears what was said.
  func hear(_ count: Int) async {
    var left = count
    while left > 0 {
      guard !waiting.isEmpty else {
        await Task.yield()
        continue
      }
      let event = waiting.removeFirst()
      guard case .programStatusReceived = event else { continue }
      store.send(.terminalEvent(event))
      left -= 1
    }
  }

  func sayAndHear(_ reports: ProgramStatusReport...) async {
    for report in reports {
      say(report)
      await hear(1)
    }
  }

  /// What Kage prints for a question on its socket.
  func snapshot(_ params: [String: String]) async throws -> String {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    HostQueryRuntime.respond(
      resource: "host-snapshot", params: params, clientFD: ends[0], terminalManager: manager, store: store)
    let end = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    var reply = Data()
    for try await byte in end.bytes { reply.append(byte) }
    let answer = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    return try #require((answer["data"] as? [[String: String]])?.first?["json"])
  }

  static func tab(in json: String) throws -> HostSnapshot.Tab {
    let snapshot = try JSONDecoder().decode(HostSnapshot.self, from: Data(json.utf8))
    return try #require(snapshot.repositories.first?.worktrees.first?.tabs.first)
  }
}

extension ProgramStatusReport {
  fileprivate var body: String {
    var pairs = ["state=\(state.rawValue)"]
    if !id.isEmpty { pairs.append("id=\(id)") }
    if let app { pairs.append("app=\(app)") }
    if let title { pairs.append("title=\(Data(title.utf8).base64EncodedString())") }
    if let message { pairs.append("msg=\(Data(message.utf8).base64EncodedString())") }
    return pairs.joined(separator: ":")
  }

  @MainActor
  fileprivate func arrives(at bridge: GhosttySurfaceBridge) {
    let states: [State: ghostty_action_program_status_state_e] = [
      .idle: GHOSTTY_ACTION_PROGRAM_STATUS_STATE_IDLE, .working: GHOSTTY_ACTION_PROGRAM_STATUS_STATE_WORKING,
    ]
    guard let state = states[state] else {
      Issue.record("\(state) isn't delivered here")
      return
    }
    var action = ghostty_action_s()
    action.tag = GHOSTTY_ACTION_PROGRAM_STATUS
    id.withCString { id in
      (app ?? "").withCString { app in
        (title ?? "").withCString { title in
          (message ?? "").withCString { message in
            action.action.program_status = ghostty_action_program_status_s(
              state: state, kind: GHOSTTY_ACTION_PROGRAM_STATUS_KIND_NONE, progress: -1, id: id, app: app,
              title: title, msg: message)
            _ = bridge.handleAction(target: ghostty_target_s(), action: action)
          }
        }
      }
    }
  }
}
