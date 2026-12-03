import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// A tab the host restored but never opened has no zmx session: showing it
/// here starts it on the host, and Attach waits for it (R3, R5).
@MainActor
struct RemoteKageTabStartTests {
  private typealias Fixtures = RemoteKagePollingFixtures
  private let key = RemoteKagePollingFixtures.key("t1")

  struct Call: Equatable, Sendable {
    var action: RemoteKageTabCommand.Action
    var worktreeID: String
    var tabID: String
  }

  nonisolated private func tab(_ id: String, running: Bool?) -> HostSnapshot.Tab {
    var tab = Fixtures.tab(id)
    tab.isSessionRunning = running
    return tab
  }

  nonisolated private func snapshot(_ tabs: [HostSnapshot.Tab]) -> HostSnapshot {
    Fixtures.snapshot(tabs: tabs)
  }

  private func state(_ snapshot: HostSnapshot) -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(status: .online, lastSnapshot: snapshot)
    state.selection = Fixtures.selection
    return state
  }

  private func store(
    _ initial: HostSnapshot,
    calls: LockIsolated<[Call]>,
    next: LockIsolated<HostSnapshot>,
    startError: RemoteKageError? = nil,
    screens: LockIsolated<Int> = LockIsolated(0),
    startGate: TestClock<Duration>? = nil,
    snapshotGate: TestClock<Duration>? = nil
  ) -> TestStoreOf<RemoteKageFeature> {
    let store = TestStore(initialState: state(initial)) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.remoteKageClient.hostTab = { _, _, action, worktreeID, tabID in
        calls.withValue { $0.append(Call(action: action, worktreeID: worktreeID, tabID: tabID)) }
        try await startGate?.sleep(for: .seconds(1))
        if let startError { throw startError }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await snapshotGate?.sleep(for: .seconds(1))
        return next.value
      }
      $0.remoteKageClient.screen = { _, _, _ in
        screens.withValue { $0 += 1 }
        return "$ ready"
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  @Test(.dependencies) func showingANotStartedTabStartsItOnceAndFetchesNoScreen() async {
    let initial = snapshot([tab("t1", running: false)])
    let calls = LockIsolated<[Call]>([])
    let screens = LockIsolated(0)
    let gate = TestClock()
    let store = store(initial, calls: calls, next: LockIsolated(initial), screens: screens, startGate: gate)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    #expect(store.state.tabStarts[key]?.phase == .sending)
    await store.send(.refreshScreen(key))
    await store.send(.attachTab(key))
    await gate.advance(by: .seconds(1))
    await store.receive(\.tabSessions.startAnswered)
    #expect(calls.value == [Call(action: .start, worktreeID: Fixtures.worktreeID, tabID: "t1")])
    #expect(screens.value == 0)
  }

  @Test(.dependencies) func aStartSettlesOnTheFirstSnapshotFetchedAfterItsAnswerAndLoadsTheScreen() async {
    let calls = LockIsolated<[Call]>([])
    let next = LockIsolated(snapshot([tab("t1", running: true)]))
    let store = store(snapshot([tab("t1", running: false)]), calls: calls, next: next)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    #expect(store.state.tabStarts[key]?.phase == .answered(afterGeneration: 0))
    await store.receive(\.snapshotResponse)
    #expect(store.state.tabStarts[key] == nil)
    await store.receive(\.screenResponse)
    #expect(store.state.screens[key] == "$ ready")
  }

  @Test(.dependencies) func aSnapshotFromBeforeTheAnswerNeverSettlesIt() async {
    let calls = LockIsolated<[Call]>([])
    let notRunning = snapshot([tab("t1", running: false)])
    let gate = TestClock()
    let store = store(notRunning, calls: calls, next: LockIsolated(notRunning), snapshotGate: gate)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    #expect(store.state.tabStarts[key]?.phase == .answered(afterGeneration: 0))
    await store.send(.snapshotResponse(Fixtures.hostID, .success(notRunning), generation: 0))
    #expect(store.state.tabStarts[key]?.phase == .answered(afterGeneration: 0))
    await gate.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    #expect(store.state.tabStarts[key]?.phase == .failed("The tab didn't start on Mini."))
  }

  @Test(.dependencies) func aFailedStartShowsTheReasonAndOnlyRetryStartsAgain() async {
    let calls = LockIsolated<[Call]>([])
    let initial = snapshot([tab("t1", running: false)])
    let store = store(initial, calls: calls, next: LockIsolated(initial), startError: .commandFailed("boom"))
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    #expect(store.state.tabStarts[key]?.phase == .failed("boom"))
    await store.send(.refreshScreen(key))
    #expect(calls.value.count == 1)
    await store.send(.tabSessions(.start(key)))
    #expect(store.state.tabStarts[key]?.phase == .sending)
    await store.receive(\.tabSessions.startAnswered)
    #expect(calls.value.count == 2)
  }

  @Test(.dependencies) func aFailedStartKeepsItsReasonWhileTheHostStillReportsTheTabNotRunning() async {
    let calls = LockIsolated<[Call]>([])
    let initial = snapshot([tab("t1", running: false)])
    let store = store(initial, calls: calls, next: LockIsolated(initial), startError: .commandFailed("boom"))
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    var later = initial
    later.machineName = "later"
    await store.send(.snapshotResponse(Fixtures.hostID, .success(later), generation: nil))
    #expect(store.state.hostStates[Fixtures.hostID]?.lastSnapshot == later)
    #expect(store.state.tabStarts[key]?.phase == .failed("boom"))
    await store.send(.refreshScreen(key))
    #expect(calls.value.count == 1)
  }

  @Test(.dependencies) func editingAHostsAddressDropsItsStartsAlongWithItsFetchGenerations() async {
    let calls = LockIsolated<[Call]>([])
    let initial = snapshot([tab("t1", running: false)])
    let gate = TestClock()
    let store = store(initial, calls: calls, next: LockIsolated(initial), startGate: gate)
    await store.send(.hostsFileChanged)
    #expect(store.state.polledHosts[Fixtures.hostID] != nil)
    await store.send(.attachTab(key))
    #expect(store.state.tabStarts[key]?.attachWhenRunning == true)
    store.state.$file.withLock { $0.hosts[0].address = "elsewhere.example" }
    await store.send(.hostsFileChanged)
    #expect(store.state.tabStarts[key] == nil)
  }

  @Test(.dependencies) func attachOnANotStartedTabStartsItAndAttachesOnceTheHostReportsItRunning() async {
    let calls = LockIsolated<[Call]>([])
    let next = LockIsolated(snapshot([tab("t1", running: true)]))
    let startGate = TestClock()
    let snapshotGate = TestClock()
    let store = store(
      snapshot([tab("t1", running: false)]), calls: calls, next: next, startGate: startGate,
      snapshotGate: snapshotGate)
    await store.send(.attachTab(key))
    #expect(!store.state.attachedTabs.contains(key))
    #expect(store.state.tabStarts[key]?.attachWhenRunning == true)
    await startGate.advance(by: .seconds(1))
    await store.receive(\.tabSessions.startAnswered)
    #expect(!store.state.attachedTabs.contains(key))
    await snapshotGate.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    #expect(store.state.attachedTabs.contains(key))
    #expect(store.state.tabStarts[key] == nil)
  }

  @Test(.dependencies) func showingAnotherTabDropsThePendingAttach() async {
    let calls = LockIsolated<[Call]>([])
    let next = LockIsolated(snapshot([tab("t1", running: true), tab("t2", running: true)]))
    let gate = TestClock()
    let store = store(
      snapshot([tab("t1", running: false), tab("t2", running: true)]), calls: calls, next: next, startGate: gate)
    await store.send(.attachTab(key))
    await store.send(.selectTab(Fixtures.selection, tabID: "t2"))
    #expect(store.state.tabStarts[key]?.attachWhenRunning == false)
    await gate.advance(by: .seconds(1))
    await store.receive(\.tabSessions.startAnswered)
    await store.receive(\.snapshotResponse)
    #expect(!store.state.attachedTabs.contains(key))
  }

  @Test(.dependencies) func aTabClosedOnTheHostDropsItsStart() async {
    let calls = LockIsolated<[Call]>([])
    let next = LockIsolated(snapshot([tab("t2", running: true)]))
    let store = store(snapshot([tab("t1", running: false), tab("t2", running: true)]), calls: calls, next: next)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    await store.receive(\.snapshotResponse)
    #expect(store.state.tabStarts.isEmpty)
  }

  @Test(.dependencies) func aFailedScreenFetchKeepsItsReasonUntilOneSucceeds() async {
    let initial = snapshot([tab("t1", running: true)])
    let store = store(initial, calls: LockIsolated([]), next: LockIsolated(initial))
    await store.send(.screenResponse(key, .failure(.commandFailed("no such session"))))
    #expect(store.state.screenErrors[key] == "no such session")
    await store.send(.screenResponse(key, .success("$")))
    #expect(store.state.screenErrors[key] == nil)
  }

  @Test(.dependencies) func anOlderHostThatDoesNotReportSessionsGetsAScreenFetchNotAStart() async {
    let initial = snapshot([tab("t1", running: nil)])
    let calls = LockIsolated<[Call]>([])
    let screens = LockIsolated(0)
    let store = store(initial, calls: calls, next: LockIsolated(initial), screens: screens)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.screenResponse)
    #expect(calls.value.isEmpty)
    #expect(screens.value == 1)
    #expect(store.state.tabStarts.isEmpty)
  }

  @Test(.dependencies) func anOlderHostAskedToStartSaysUpdate() async {
    let initial = snapshot([tab("t1", running: false)])
    let store = store(initial, calls: LockIsolated([]), next: LockIsolated(initial), startError: .needsUpdate)
    await store.send(.selectTab(Fixtures.selection, tabID: "t1"))
    await store.receive(\.tabSessions.startAnswered)
    #expect(store.state.tabStarts[key]?.phase == .failed("Update Kage on Mini to start its tabs from this Mac."))
  }

  // MARK: - What the preview shows.

  @Test func thePreviewSaysStartingInsteadOfLoading() {
    let notStarted = tab("t1", running: false)
    #expect(
      RemoteKageTabPreview.resolve(
        tab: notStarted, screen: nil, screenError: nil, start: RemoteKageTabStart(phase: .sending)) == .starting)
    #expect(
      RemoteKageTabPreview.resolve(
        tab: notStarted, screen: nil, screenError: nil,
        start: RemoteKageTabStart(phase: .answered(afterGeneration: 3))) == .starting)
    #expect(
      RemoteKageTabPreview.resolve(
        tab: notStarted, screen: nil, screenError: nil, start: RemoteKageTabStart(phase: .failed("boom")))
        == .failed("boom", retry: .start))
  }

  @Test func aFailedScreenShowsItsReasonWithRetryNeverAnEndlessSpinner() {
    let running = tab("t1", running: true)
    #expect(
      RemoteKageTabPreview.resolve(tab: running, screen: nil, screenError: "gone", start: nil)
        == .failed("gone", retry: .refresh))
    #expect(RemoteKageTabPreview.resolve(tab: running, screen: nil, screenError: nil, start: nil) == .loading)
    #expect(RemoteKageTabPreview.resolve(tab: running, screen: "$", screenError: "old", start: nil) == .screen("$"))
    #expect(
      RemoteKageTabPreview.resolve(tab: tab("t1", running: nil), screen: nil, screenError: "gone", start: nil)
        == .failed("gone", retry: .refresh))
  }
}
