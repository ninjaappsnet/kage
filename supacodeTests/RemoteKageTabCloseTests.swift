import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Closing a remote tab from this Mac (R4, R5).
@MainActor
struct RemoteKageTabCloseTests {
  private typealias Fixtures = RemoteKagePollingFixtures
  private let key = RemoteKagePollingFixtures.key("t1")

  private func state(_ configure: (inout RemoteKageFeature.State) -> Void = { _ in }) -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
      status: .online, lastSnapshot: Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")]))
    state.selection = Fixtures.selection
    configure(&state)
    return state
  }

  private func store(
    _ initial: RemoteKageFeature.State,
    calls: LockIsolated<[RemoteKageTabStartTests.Call]>,
    error: RemoteKageError? = nil
  ) -> TestStoreOf<RemoteKageFeature> {
    let store = TestStore(initialState: initial) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.remoteKageClient.hostTab = { _, _, action, worktreeID, tabID in
        calls.withValue { $0.append(.init(action: action, worktreeID: worktreeID, tabID: tabID)) }
        if let error { throw error }
      }
      $0.remoteKageClient.snapshot = { _ in Fixtures.snapshot(tabs: [Fixtures.tab("t2")]) }
      $0.remoteKageClient.screen = { _, _, _ in "$" }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  @Test(.dependencies) func closeRunsHostTabCloseAndTheTabLeavesWithTheNextSnapshot() async {
    let calls = LockIsolated<[RemoteKageTabStartTests.Call]>([])
    let store = store(state(), calls: calls)
    await store.send(.tabSessions(.close(key)))
    #expect(store.state.closingTabs.contains(key))
    await store.receive(\.tabSessions.closeAnswered)
    #expect(calls.value == [.init(action: .close, worktreeID: Fixtures.worktreeID, tabID: "t1")])
    await store.receive(\.snapshotResponse)
    #expect(store.state.tab(for: key) == nil)
    #expect(store.state.closingTabs.isEmpty)
  }

  @Test(.dependencies) func anAttachedTabIsDetachedBeforeItCloses() async {
    let store = store(state { $0.attachedTabs = [key] }, calls: LockIsolated([]))
    await store.send(.tabSessions(.close(key)))
    #expect(!store.state.attachedTabs.contains(key))
  }

  @Test(.dependencies) func aFailedCloseShowsTheHostsReason() async {
    let store = store(state(), calls: LockIsolated([]), error: .commandFailed("Tab not found: t1"))
    await store.send(.tabSessions(.close(key)))
    await store.receive(\.tabSessions.closeAnswered)
    #expect(store.state.lastError == "Tab not found: t1")
    #expect(store.state.closingTabs.isEmpty)
  }

  @Test(.dependencies) func anOlderHostAskedToCloseSaysUpdate() async {
    let store = store(state(), calls: LockIsolated([]), error: .needsUpdate)
    await store.send(.tabSessions(.close(key)))
    await store.receive(\.tabSessions.closeAnswered)
    #expect(store.state.lastError == "Update Kage on Mini to close its tabs from this Mac.")
  }

  @Test func closingAsksFirstUnlessThisMacNeverConfirms() {
    #expect(RemoteKageTabClose.needsConfirmation(.never) == false)
    #expect(RemoteKageTabClose.needsConfirmation(.busy))
    #expect(RemoteKageTabClose.needsConfirmation(.always))
  }

  @Test func theCommandNamesTheWorktreeTheWayTheHostCLIReadsIt() {
    #expect(
      RemoteKageTabCommand.arguments(action: .close, worktreeID: "/tmp/my repo", tabID: "T")
        == ["host", "tab", "close", "-w", WorktreeStatusQueryResponse.encoded(id: "/tmp/my repo"), "--tab", "T"])
    #expect(
      RemoteKageTabCommand.arguments(action: .start, worktreeID: "/tmp/r", tabID: "T")
        == ["host", "tab", "start", "-w", WorktreeStatusQueryResponse.encoded(id: "/tmp/r"), "--tab", "T"])
  }
}
