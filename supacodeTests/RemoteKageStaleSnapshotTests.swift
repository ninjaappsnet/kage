import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

private typealias Fixtures = RemoteKagePollingFixtures

@MainActor
private enum StaleFetch {
  static let now = Date(timeIntervalSince1970: 1_000_000)
  static let earlier = Date(timeIntervalSince1970: 0)
  static let notificationID = "n1"

  static func snapshot(unread: Bool) -> HostSnapshot {
    var snapshot = Fixtures.snapshot(tabs: [Fixtures.tab("t1")])
    snapshot.repositories[0].worktrees[0].notifications =
      unread
      ? [
        HostSnapshot.Notification(id: notificationID, tabID: "t1", title: "Done", body: "", createdAt: 1, isRead: false)
      ]
      : []
    snapshot.repositories[0].worktrees[0].unreadNotificationCount = unread ? 1 : 0
    return snapshot
  }

  static func replacedFetchSnapshot() -> HostSnapshot {
    var snapshot = Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")])
    snapshot.repositories[0].worktrees[0].unreadNotificationCount = 7
    return snapshot
  }

  static func stateWithSecondFetchInFlight(
    status: RemoteKageFeature.HostStatus = .online
  ) -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
      status: status, lastSnapshot: snapshot(unread: true), lastUpdated: earlier)
    var reads = RemoteKageNotificationReads()
    let request = reads.begin(worktreeID: Fixtures.worktreeID, scope: .one(notificationID))
    reads.acknowledge(request, afterFetch: 1)
    state.notificationReads[Fixtures.hostID] = reads
    state.fetchGenerations[Fixtures.hostID] = 2
    state.snapshotsInFlight.insert(Fixtures.hostID)
    return state
  }

  static func store(status: RemoteKageFeature.HostStatus) -> TestStoreOf<RemoteKageFeature> {
    let store = TestStore(initialState: stateWithSecondFetchInFlight(status: status)) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  static func send(
    _ action: RemoteKageFeature.Action,
    from status: RemoteKageFeature.HostStatus = .online,
    expecting change: (inout RemoteKageFeature.State) -> Void = { _ in }
  ) async {
    let store = store(status: status)
    var expected = store.state
    change(&expected)
    await store.send(action)
    #expect(store.state == expected)
  }
}

@MainActor
struct RemoteKageStaleSnapshotTests {
  @Test(.dependencies) func aReplyFromAReplacedFetchChangesNothing() async {
    await StaleFetch.send(
      .snapshotResponse(Fixtures.hostID, .success(StaleFetch.replacedFetchSnapshot()), generation: 1))
  }

  @Test(.dependencies) func aReplyFromAReplacedFetchDoesNotBringAnUnreachableHostOnline() async {
    await StaleFetch.send(
      .snapshotResponse(Fixtures.hostID, .success(StaleFetch.replacedFetchSnapshot()), generation: 1),
      from: RemoteKageFeature.HostStatus(.unreachable("down")))
  }

  @Test(.dependencies) func theCurrentFetchsReplyIsApplied() async {
    let fresh = StaleFetch.snapshot(unread: false)
    await StaleFetch.send(.snapshotResponse(Fixtures.hostID, .success(fresh), generation: 2)) {
      Self.applied(fresh, &$0)
      #expect($0.notificationReads[Fixtures.hostID]?.isEmpty == true)
    }
  }

  @Test(.dependencies) func aReplyWithoutAFetchNumberCountsAsTheCurrentFetch() async {
    let fresh = StaleFetch.snapshot(unread: false)
    await StaleFetch.send(.snapshotResponse(Fixtures.hostID, .success(fresh))) {
      Self.applied(fresh, &$0)
    }
  }

  private static func applied(_ snapshot: HostSnapshot, _ state: inout RemoteKageFeature.State) {
    state.snapshotsInFlight.remove(Fixtures.hostID)
    state.pollSchedules[Fixtures.hostID, default: RemoteKagePollSchedule()].recordSuccess()
    state.notificationReads[Fixtures.hostID]?.snapshotApplied(fetchGeneration: 2)
    state.hostStates[Fixtures.hostID]?.lastSnapshot = snapshot
    state.hostStates[Fixtures.hostID]?.lastUpdated = StaleFetch.now
  }
}

@MainActor
struct RemoteKageStaleFailureTests {
  @Test(.dependencies) func aFailureFromAReplacedFetchChangesNothing() async {
    await StaleFetch.send(.snapshotResponse(Fixtures.hostID, .failure(.unreachable("down")), generation: 1))
  }

  @Test(.dependencies) func theCurrentFetchsFailureMarksTheHostAndBacksOff() async {
    await StaleFetch.send(.snapshotResponse(Fixtures.hostID, .failure(.unreachable("down")), generation: 2)) {
      $0.snapshotsInFlight.remove(Fixtures.hostID)
      $0.pollSchedules[Fixtures.hostID, default: RemoteKagePollSchedule()].recordFailure()
      $0.hostStates[Fixtures.hostID]?.status = RemoteKageFeature.HostStatus(.unreachable("down"))
    }
  }
}
