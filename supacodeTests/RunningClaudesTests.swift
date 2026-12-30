import ComposableArchitecture
import Darwin
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct RunningClaudesTests {
  private static let surface = UUID()
  private static let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)

  private var state = AgentPresenceFeature.State()

  private mutating func send(_ action: AgentPresenceFeature.Action) {
    _ = AgentPresenceFeature().reduce(into: &state, action: action)
  }

  private mutating func find(_ status: ClaudeSessionFile.Status, pid: pid_t = 20) {
    send(.runningClaudesFound([RunningClaude(surfaceID: Self.surface, pid: pid, status: status)]))
  }

  private mutating func report(_ state: ProgramStatusReport.State) throws {
    let body = "state=\(state.rawValue):app=claude-code"
    send(.programStatusReceived(surfaceID: Self.surface, report: try #require(ProgramStatusReport.parse(body: body))))
  }

  @Test(arguments: [
    (ClaudeSessionFile.Status.idle, AgentPresenceFeature.Activity.idle), (.busy, .busy), (.waiting, .awaitingInput),
  ])
  mutating func aClaudeThatNeverReportsIsShownWithWhatItDoes(
    _ status: ClaudeSessionFile.Status, _ activity: AgentPresenceFeature.Activity
  ) {
    find(status)
    #expect(state.agents(across: [Self.surface], badgesEnabled: true) == [.init(agent: .claude, activity: activity)])
    #expect(state.records[Self.key]?.pids == [20])
    #expect(state.subagentsBySurface[Self.surface] == nil, "Kage can't tell what runs under it")
  }

  @Test mutating func whatItDoesFollowsItsFile() {
    find(.idle)
    find(.busy)
    #expect(state.records[Self.key]?.activity == .busy)
    find(.idle, pid: 21)
    #expect(state.records[Self.key]?.activity == .idle)
    #expect(state.records[Self.key]?.pids == [21], "another Claude was started in the tab")
  }

  @Test mutating func aQuestionSeenOnTheMacStaysSeenUntilClaudeDoesSomethingElse() {
    find(.waiting)
    send(.clearAttention(surfaces: [Self.surface]))
    find(.waiting)
    #expect(state.records[Self.key]?.activity == .idle)
    find(.busy)
    find(.waiting)
    #expect(state.records[Self.key]?.activity == .awaitingInput)
  }

  @Test mutating func aClaudeThatReportsIsLeftToItsReports() throws {
    try report(.working)
    let reported = state
    find(.idle)
    #expect(state == reported)
  }

  @Test mutating func aReportThatComesLaterTakesOver() throws {
    find(.idle)
    try report(.working)
    find(.idle)
    #expect(state.records[Self.key]?.activity == .busy)
    try report(.clear)
    #expect(state.records.isEmpty)
  }

  @Test mutating func aClaudeKagesHooksReportedIsLeftToThem() {
    send(
      .restoreFromSnapshotChecked(records: [Self.key: .init(alivePids: [20], activity: .compacting, source: .hook)]))
    find(.busy)
    #expect(state.records[Self.key]?.activity == .compacting)
  }

  @Test mutating func itGoesWithItsProcess() {
    find(.idle)
    send(.livenessSweepResult(snapshot: [Self.key: [20]], alive: [Self.key: []]))
    #expect(state.records.isEmpty)
    #expect(state.bySurface.isEmpty)
  }

  @Test mutating func aFoundClaudeIsNotSavedBecauseItIsFoundAgain() {
    find(.idle)
    #expect(state.agentsBySurface().isEmpty)
  }

  @Test func kageLooksWhileItRuns() async {
    let clock = TestClock()
    let found = RunningClaude(surfaceID: Self.surface, pid: getpid(), status: .idle)
    let store = TestStore(initialState: AgentPresenceFeature.State()) {
      AgentPresenceFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.runningClaudes.find = { [found] }
    }
    store.exhaustivity = .off
    await store.send(.start)
    #expect(store.state.records.isEmpty)
    await clock.advance(by: RunningClaudesClient.interval)
    await store.receive(\.runningClaudesFound)
    #expect(store.state.bySurface == [Self.surface: [.claude]])
    await store.send(.stop)
    await store.finish()
  }

  @Test(.timeLimit(.minutes(2)))
  func theClaudeOfATabIsFoundByItsProcessAndItsOwnFile() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    let pid = try await claudes.pid(line.started)
    let surface = try #require(UUID(uuidString: claudes.surface))
    let sockets = host.root.appending(path: "z").path(percentEncoded: false)
    let find = { RunningClaude.all(sockets: sockets, home: host.paths.home).filter { $0.surfaceID == surface } }
    #expect(find().isEmpty, "it hasn't said what it does")
    let folder = host.paths.home.appending(path: ".claude/sessions", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = "{\"pid\":\(pid),\"sessionId\":\"\(UUID().uuidString.lowercased())\",\"status\":\"busy\"}"
    try Data(file.utf8).write(to: folder.appending(path: "\(pid).json"))
    #expect(find() == [RunningClaude(surfaceID: surface, pid: pid, status: .busy)])
    kill(pid, SIGKILL)
    #expect(try await host.eventually { find().isEmpty })
  }
}
