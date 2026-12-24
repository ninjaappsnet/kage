import ComposableArchitecture
import Darwin
import DependenciesTestSupport
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct SubagentPresenceTests {
  @Test func aSubagentIsListedFromItsStartToItsEnd() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working))
    #expect(kage.list == [])
    kage.hear(.subagent("a", "walk the walls"))
    #expect(kage.list == ["walk the walls"])
    kage.hear(.subagentCleared("a"))
    #expect(kage.list == [])
  }

  @Test func theOneThatRunsLongestComesFirst() {
    var kage = SubagentKage()
    kage.hear(
      .claude(.idle), .claude(.working), .subagent("a", "first"), .subagent("b", "second"), .subagent("c", "third"),
      .subagent("b", "second again"))
    #expect(kage.list == ["first", "second again", "third"])
  }

  @Test func oneThatIsWokenAgainUnderItsIdRunsAnew() {
    var kage = SubagentKage()
    kage.hear(
      .claude(.idle), .claude(.working), .subagent("a", "first"), .subagent("b", "second"), .subagentCleared("a"),
      .subagent("a", "first"))
    #expect(kage.list == ["second", "first"])
  }

  @Test func oneWithoutADescriptionCounts() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", nil), .subagent("b", "second"))
    #expect(kage.list == [nil, "second"])
  }

  @Test func theEndOfOneEndsWhatStandsBelowItsId() {
    var kage = SubagentKage()
    kage.hear(
      .claude(.idle), .claude(.working), .subagent("a", "a"), .subagent("a/b", "below a"), .subagent("ab", "beside a"),
      .subagentCleared("a"))
    #expect(kage.list == ["beside a"])
  }

  @Test(arguments: [ProgramStatusReport.State.idle, .done])
  func idleOrDoneEndsOneWhoseEndWasMissed(_ quiet: ProgramStatusReport.State) {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.hear(.claude(quiet))
    #expect(kage.list == [])
  }

  @Test(arguments: [ProgramStatusReport.State.blocked, .error, .working])
  func theOtherStatesOfTheSessionEndNone(_ state: ProgramStatusReport.State) {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"), .claude(state))
    #expect(kage.list == ["a"])
    kage.hear(.subagent("b", "b"))
    #expect(kage.list == ["a", "b"])
  }

  @Test func untilTheFirstIdleOrDoneItCannotTell() {
    var kage = SubagentKage()
    kage.hear(.claude(.working), .subagent("a", "a"))
    #expect(kage.list == nil)
    kage.hear(.subagentCleared("a"), .claude(.done))
    #expect(kage.list == [])
  }

  @Test func afterARestartOfKageItCannotTell() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.restart()
    #expect(kage.activity == .idle)
    #expect(kage.list == nil)
    kage.hear(.subagent("b", "b"))
    #expect(kage.list == nil)
    kage.hear(.claude(.working), .subagent("c", "c"))
    #expect(kage.list == nil)
    kage.hear(.claude(.done))
    #expect(kage.list == [])
  }

  @Test func afterReportsMayHaveGotLostItCannotTell() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.send(.programStatusInterrupted(surfaceID: kage.surface))
    #expect(kage.activity == .busy)
    #expect(kage.list == nil)
    kage.hear(.subagentCleared("a"), .claude(.done))
    #expect(kage.list == [])
  }

  @Test func theEndOfTheSessionEndsThemAndALateReportBringsNoneBack() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"), .cleared)
    #expect(kage.list == nil)
    kage.hear(.subagent("a", "a"), .claude(.idle), .subagent("a", "a"))
    #expect(kage.list == [])
  }

  @Test(arguments: [true, false]) func aReturningPromptEndsThem(_ hasHook: Bool) {
    var kage = SubagentKage()
    if hasHook { kage.hook("session_start", pid: 4711) }
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.promptReturns()
    #expect(kage.activity == (hasHook ? .idle : nil))
    #expect(kage.list == nil)
  }

  @Test(.dependencies, .timeLimit(.minutes(1)))
  func aReturningPromptEndsThemAlsoAfterAnErrorWhichStays() async throws {
    let reports: [ProgramStatusReport] = [
      .claude(.idle), .claude(.working), .subagent("a", "walk the walls"), .claude(.error),
    ]
    var kage = SubagentKage()
    let mac = await SubagentMac()
    for report in reports {
      kage.hear(report)
      await mac.sayAndHear(report)
    }
    kage.promptReturns()
    #expect(kage.activity == .error)
    #expect(kage.list == nil)
    kage.hear(.subagent("a", "walk the walls"), .claude(.working), .subagent("b", "b"))
    #expect(kage.list == nil)
    kage.hear(.subagentCleared("b"), .claude(.done))
    #expect(kage.list == [])

    mac.store.send(.terminalEvent(.programStatusPromptReturned(surfaceID: mac.surface)))
    let told = try SubagentMac.tab(in: try await mac.snapshot(DeviceSubagents.question))
    #expect(told.agents.map(\.activity) == ["error"])
    #expect(told.subagents == nil)
  }

  @Test(arguments: [ProgramStatusReport.State.idle, .done], [true, false])
  func whatItKnewStaysKnownWhenOnlyThePromptTellsOfTheEnd(
    _ quiet: ProgramStatusReport.State, _ isInterrupted: Bool
  ) {
    var kage = SubagentKage()
    kage.hear(.claude(quiet))
    kage.promptReturns()
    #expect(kage.list == [])
    if isInterrupted { kage.send(.programStatusInterrupted(surfaceID: kage.surface)) }
    kage.hear(.claude(.working))
    #expect(kage.list == (isInterrupted ? nil : []))
    kage.hear(.subagent("a", "a"))
    #expect(kage.list == (isInterrupted ? nil : ["a"]))
    kage.hear(.subagentCleared("a"), .claude(.done))
    #expect(kage.list == [])
  }

  @Test func aSessionWhoseProcessIsGoneHasNone() {
    var kage = SubagentKage()
    kage.hook("session_start", pid: 4711)
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.itsProcessesAreGone()
    #expect(kage.activity == nil)
    #expect(kage.list == nil)
  }

  @Test(arguments: [ProgramStatusReport.State.working, .error], [Set<pid_t>([1, 2]), [1]])
  func aProcessSeenGoneBesideTheNextOnesLeavesNone(_ last: ProgramStatusReport.State, _ snapshot: Set<pid_t>) {
    var kage = SubagentKage()
    kage.hook("session_start", pid: 1)
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"), .claude(last))
    kage.hook("session_start", pid: 2)
    kage.sees(gone: 1, in: snapshot)
    #expect(kage.record?.pids == [2])
    #expect(kage.list == nil)
    kage.hear(.claude(.working), .subagent("b", "b"))
    #expect(kage.list == nil)
    kage.hear(.subagentCleared("b"), .claude(.done))
    #expect(kage.list == [])
  }

  @Test(arguments: [ProgramStatusReport.State.idle, .done])
  func afterAClaudeInsideAnotherOnesTabEndedByItsHookItCannotTell(_ quiet: ProgramStatusReport.State) {
    var kage = SubagentKage()
    kage.hook("session_start", pid: 1)
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.hook("session_start", pid: 2)
    #expect(kage.record?.pids == [1, 2])
    kage.hook("session_end", pid: 2)
    kage.hook("idle", pid: 2)
    #expect(kage.record?.pids == [1])
    #expect(kage.list == nil)
    kage.hear(.subagent("b", "b"), .subagentCleared("a"), .subagentCleared("b"))
    #expect(kage.list == nil)
    kage.hear(.claude(quiet))
    #expect(kage.list == [])
  }

  @Test(arguments: [ProgramStatusReport.State.idle, .done])
  func aProcessSeenGoneAfterTheNextOnesIdleTakesItsNumberUntilItsNext(_ quiet: ProgramStatusReport.State) {
    var kage = SubagentKage()
    kage.hook("session_start", pid: 1)
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.hook("session_start", pid: 2)
    kage.hear(.claude(.idle))
    #expect(kage.list == [])
    kage.sees(gone: 1, in: [1, 2])
    #expect(kage.list == nil)
    kage.hear(.claude(.working), .subagent("b", "b"), .subagentCleared("b"))
    #expect(kage.list == nil)
    kage.hear(.claude(quiet))
    #expect(kage.list == [])
  }

  @Test func aClosedTabHasNone() {
    var kage = SubagentKage()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    kage.send(.surfaceClosed(kage.surface))
    #expect(kage.list == nil)
  }

  @Test func eachTabHasItsOwn() {
    var kage = SubagentKage()
    let other = UUID()
    kage.hear(.claude(.idle), .claude(.working), .subagent("a", "a"))
    for report in [ProgramStatusReport.claude(.idle), .claude(.working), .subagent("a", "of the other")] {
      kage.send(.programStatusReceived(surfaceID: other, report: report))
    }
    kage.hear(.subagentCleared("a"))
    #expect(kage.state.subagentsBySurface == [kage.surface: [], other: ["of the other"]])
  }

  @Test func reportsOfAnotherProgramListNone() {
    var kage = SubagentKage()
    kage.hear(
      ProgramStatusReport(state: .idle, app: "codex"), ProgramStatusReport(state: .working, app: "codex"),
      ProgramStatusReport(state: .working, id: "a", app: "codex", title: "a"))
    #expect(kage.list == nil)
    kage.hear(
      .claude(.idle), .claude(.working), ProgramStatusReport(state: .working, id: "a", app: "codex", title: "a"))
    #expect(kage.list == [])
  }

  @Test(arguments: SubagentRecording.names) func whatClaudeCodeReportedGivesTheRightNumbers(_ name: String) throws {
    let recorded = try SubagentRecording(name)
    var kage = SubagentKage()
    var most = 0
    for report in recorded.reports {
      kage.hear(report)
      let list = try #require(kage.list, "the first report is idle")
      most = max(most, list.count)
      if report.isRoot, [.idle, .done].contains(report.state) { #expect(list == []) }
      if !report.isRoot, report.state == .working { #expect(list.contains(report.title)) }
    }
    #expect(kage.list == [])
    #expect(most == recorded.most)
  }
}

/// Kage's real reducer with one tab.
@MainActor
struct SubagentKage {
  private(set) var state = AgentPresenceFeature.State()
  let surface = UUID()
  private let reducer = AgentPresenceFeature()

  var list: [String?]? { state.subagentsBySurface[surface] }
  var activity: AgentPresenceFeature.Activity? { record?.activity }
  var record: AgentPresenceFeature.PresenceRecord? {
    state.records[AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)]
  }

  mutating func send(_ action: AgentPresenceFeature.Action) {
    _ = reducer.reduce(into: &state, action: action)
  }

  mutating func hear(_ reports: ProgramStatusReport..., isLate: Bool = false) {
    for var report in reports {
      report.isLate = report.isLate || isLate
      send(.programStatusReceived(surfaceID: surface, report: report))
    }
  }

  mutating func hook(_ event: String, pid: pid_t) {
    send(.hookEventReceived(AgentHookEvent(agent: "claude", event: event, surfaceID: surface, pid: pid)))
  }

  mutating func promptReturns() {
    send(.programStatusPromptReturned(surfaceID: surface))
  }

  mutating func itsProcessesAreGone() {
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)
    send(.livenessSweepResult(snapshot: [key: record?.pids ?? []], alive: [key: []]))
  }

  mutating func sees(gone pid: pid_t, in snapshot: Set<pid_t>) {
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)
    send(.livenessSweepResult(snapshot: [key: snapshot], alive: [key: snapshot.subtracting([pid])]))
  }

  mutating func restart() {
    let kept = state.agentsBySurface()[surface] ?? []
    state = AgentPresenceFeature.State()
    guard !kept.isEmpty else { return }
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)
    send(
      .restoreFromSnapshotChecked(records: [
        key: .init(alivePids: Set(kept.flatMap(\.pids)), activity: .idle, source: .programStatus(.idle))
      ]))
  }
}

extension ProgramStatusReport {
  static func subagent(_ id: String, _ description: String?) -> Self {
    ProgramStatusReport(state: .working, id: id, app: "claude-code", title: description)
  }

  static func subagentCleared(_ id: String) -> Self { ProgramStatusReport(state: .clear, id: id) }

  static var cleared: Self { ProgramStatusReport(state: .clear) }
}

/// What the installed Claude Code reported in a made-up session: `scripts/check-claude-subagents.sh --record`.
nonisolated struct SubagentRecording {
  static let names = [
    "foreground", "background", "nested", "stopped", "woken", "wordy", "escaped", "escaped_beside", "escaped_waiting",
  ]

  let reports: [ProgramStatusReport]
  /// The most subagents that ran at once.
  let most: Int

  init(_ name: String) throws {
    let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/claude-subagents")
    let bodies = try JSONDecoder().decode(
      [String].self, from: Data(contentsOf: folder.appending(path: name + ".json")))
    reports = bodies.compactMap(ProgramStatusReport.parse)
    try #require(reports.count == bodies.count)
    most = ["background", "nested"].contains(name) ? 2 : 1
  }
}
