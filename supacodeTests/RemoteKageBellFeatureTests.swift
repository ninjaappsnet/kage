import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import Testing

@testable import supacode

/// The viewer side of the remote bell and pull requests: what a host's
/// notifications and pull request look like here, and how reading, dismissing
/// and viewing a tab stay in step with the host.
@MainActor
struct RemoteKageBellFeatureTests {
  private typealias Fixtures = RemoteKagePollingFixtures
  private let now = Date(timeIntervalSince1970: 1_000_000)

  nonisolated private static func notification(_ id: String, tab: String? = "t1") -> HostSnapshot.Notification {
    HostSnapshot.Notification(
      id: id, tabID: tab, title: "Done", body: "Finished", createdAt: 1_000, isRead: false)
  }

  /// The fixture host snapshot with the bell fields set on its one worktree.
  nonisolated private static func snapshot(
    notifications: [HostSnapshot.Notification]?,
    count: Int?,
    pullRequest: HostSnapshot.PullRequest? = nil
  ) -> HostSnapshot {
    var snapshot = Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")])
    snapshot.repositories[0].worktrees[0].notifications = notifications
    snapshot.repositories[0].worktrees[0].unreadNotificationCount = count
    snapshot.repositories[0].worktrees[0].pullRequest = pullRequest
    return snapshot
  }

  private func onlineState(
    _ snapshot: HostSnapshot,
    _ configure: (inout RemoteKageFeature.State) -> Void = { _ in }
  ) -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
      status: .online, lastSnapshot: snapshot, lastUpdated: now)
    configure(&state)
    return state
  }

  nonisolated private static var threeNotifications: [HostSnapshot.Notification] {
    [Self.notification("n1"), Self.notification("n2", tab: "t2"), Self.notification("n3")]
  }

  // MARK: - What the host reported.

  @Test func theAccessorsReadTheHostsNotificationsAndCount() {
    let state = onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 7))
    #expect(state.notifications(for: Fixtures.selection)?.map(\.id) == ["n1", "n2", "n3"])
    #expect(state.unreadNotificationCount(for: Fixtures.selection) == 7)
  }

  @Test func anOlderHostWithoutTheFieldsReportsNilNotZero() {
    let state = onlineState(Self.snapshot(notifications: nil, count: nil))
    #expect(state.notifications(for: Fixtures.selection) == nil)
    #expect(state.unreadNotificationCount(for: Fixtures.selection) == nil)
    #expect(state.pullRequest(for: Fixtures.selection) == nil)
  }

  @Test func aSelectionTheHostDoesNotHaveHasNoNotifications() {
    let state = onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))
    let gone = RemoteKageSelection(hostID: Fixtures.hostID, worktreeID: "/gone")
    #expect(state.notifications(for: gone) == nil)
    #expect(state.unreadNotificationCount(for: gone) == nil)
  }

  // MARK: - Pull requests.

  private var hostPullRequest: HostSnapshot.PullRequest {
    HostSnapshot.PullRequest(
      number: 42,
      numberSigil: "!",
      title: "Add the bell",
      state: "OPEN",
      isDraft: true,
      url: "https://example.com/pr/42",
      reviewDecision: "APPROVED",
      mergeable: "MERGEABLE",
      mergeStateStatus: "CLEAN",
      additions: 10,
      deletions: 3,
      headRefName: "feat/bell",
      baseRefName: "main",
      authorLogin: "ahmet",
      checks: [
        HostSnapshot.Check(
          name: "build", detailsUrl: "https://ci/1", status: "COMPLETED", conclusion: "SUCCESS", state: nil)
      ]
    )
  }

  @Test func theHostsPullRequestMapsBackToAForgePullRequest() throws {
    let state = onlineState(Self.snapshot(notifications: [], count: 0, pullRequest: hostPullRequest))
    let pullRequest = try #require(state.pullRequest(for: Fixtures.selection))
    #expect(pullRequest.number == 42)
    #expect(pullRequest.numberSigil == "!")
    #expect(pullRequest.title == "Add the bell")
    #expect(pullRequest.state == .open)
    #expect(pullRequest.isDraft)
    #expect(pullRequest.url == "https://example.com/pr/42")
    #expect(pullRequest.reviewDecision == "APPROVED")
    #expect(pullRequest.mergeable == "MERGEABLE")
    #expect(pullRequest.mergeStateStatus == "CLEAN")
    #expect(pullRequest.additions == 10)
    #expect(pullRequest.deletions == 3)
    #expect(pullRequest.headRefName == "feat/bell")
    #expect(pullRequest.baseRefName == "main")
    #expect(pullRequest.authorLogin == "ahmet")
    #expect(
      pullRequest.statusCheckRollup
        == ForgePullRequestStatusCheckRollup(checks: [
          ForgePullRequestStatusCheck(
            name: "build", detailsUrl: "https://ci/1", status: "COMPLETED", conclusion: "SUCCESS", state: nil)
        ]))
    // The host does not send these.
    #expect(pullRequest.updatedAt == nil)
    #expect(pullRequest.mergedAt == nil)
    #expect(pullRequest.commitsCount == nil)  // an older host leaves it out
    #expect(pullRequest.mergeQueueEntry == nil)
  }

  @Test func theWireStateMapsThroughPullRequestState() {
    var wire = hostPullRequest
    wire.state = "MERGED"
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).state == .merged)
    wire.state = "closed"
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).state == .closed)
    wire.state = "weird"
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).state == .unknown("WEIRD"))
  }

  @Test func theCommitCountComesAcrossWhenTheHostSendsIt() {
    var wire = hostPullRequest
    wire.commitsCount = 3
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).commitsCount == 3)
  }

  @Test func aPullRequestWithoutChecksHasNoRollup() {
    var wire = hostPullRequest
    wire.checks = nil
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).statusCheckRollup == nil)
    wire.checks = []
    #expect(RemoteKagePullRequestMapping.forgePullRequest(wire).statusCheckRollup?.checks == [])
  }

  @Test func aWorktreeWithoutAPullRequestHasNone() {
    let state = onlineState(Self.snapshot(notifications: [], count: 0))
    #expect(state.pullRequest(for: Fixtures.selection) == nil)
  }

  // MARK: - Reading and dismissing.

  @Test(.dependencies) func readingOneHidesItAtOnceAsksTheHostThenWaitsForALaterSnapshot() async {
    let clock = TestClock()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, cliPath, action, worktreeID, notificationID in
        calls.withValue { $0.append("\(cliPath) \(action.rawValue) \(worktreeID) \(notificationID ?? "all")") }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [Self.notification("n2", tab: "t2"), Self.notification("n3")], count: 2)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n1"))
    // Hidden before the host has answered.
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n2", "n3"])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 2)

    await store.receive(\.notificationSyncSucceeded)
    #expect(
      calls.value == [
        "/Applications/Kage.app/Contents/Resources/bin/supacode read \(Fixtures.worktreeID) n1"
      ])
    // Acknowledged, still overlaid until a snapshot that started afterwards arrives.
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 2)
    #expect(store.state.notificationReads[Fixtures.hostID]?.isEmpty == false)

    await clock.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    #expect(store.state.notificationReads[Fixtures.hostID]?.isEmpty == true)
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n2", "n3"])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 2)
  }

  @Test(.dependencies) func readingAllSendsNoNotificationID() async {
    let clock = TestClock()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 12))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, action, _, notificationID in
        calls.withValue { $0.append("\(action.rawValue) \(notificationID ?? "all")") }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [], count: 0)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsRead(Fixtures.selection, notificationID: nil))
    #expect(store.state.notifications(for: Fixtures.selection) == [])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 0)
    await store.receive(\.notificationSyncSucceeded)
    #expect(calls.value == ["read all"])
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func dismissingUsesTheDismissAction() async {
    let clock = TestClock()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, action, _, notificationID in
        calls.withValue { $0.append("\(action.rawValue) \(notificationID ?? "all")") }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [], count: 0)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsDismissed(Fixtures.selection, notificationID: "n3"))
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n1", "n2"])
    await store.receive(\.notificationSyncSucceeded)
    #expect(calls.value == ["dismiss n3"])
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func readingANotificationTheHostNoLongerListsSendsNothing() async {
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      // No notificationCommand override: a call would fail the test.
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.notificationsRead(Fixtures.selection, notificationID: "not-listed"))
    let gone = RemoteKageSelection(hostID: Fixtures.hostID, worktreeID: "/gone")
    await store.send(.notificationsRead(gone, notificationID: nil))
    #expect(store.state.notificationReads[Fixtures.hostID]?.isEmpty ?? true)
  }

  // MARK: - Viewing a tab.

  @Test(.dependencies) func showingATabMarksOnlyThatTabsNotificationsRead() async {
    let clock = TestClock()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, action, _, notificationID in
        calls.withValue { $0.append("\(action.rawValue) \(notificationID ?? "all")") }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [Self.notification("n2", tab: "t2")], count: 1)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n2"])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 1)
    await store.receive(\.notificationSyncSucceeded)
    await store.receive(\.notificationSyncSucceeded)
    // One command per notification of that tab, in the host's order.
    #expect(calls.value == ["read n1", "read n3"])
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func showingATabWithNothingUnreadSendsNothing() async {
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      // No notificationCommand override: a call would fail the test.
    }
    // Off only for the shared hosts file the fixture seeds; an unexpected
    // effect still fails the test through the unimplemented client.
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t-other"))
    // An older host has no notifications to mark.
    let older = TestStore(initialState: onlineState(Self.snapshot(notifications: nil, count: nil))) {
      RemoteKageFeature()
    }
    older.exhaustivity = .off(showSkippedAssertions: false)
    await older.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
  }

  @Test(.dependencies) func showingATabTwiceDoesNotReadItTwice() async {
    let clock = TestClock()
    let calls = LockIsolated(0)
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in calls.withValue { $0 += 1 } }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [Self.notification("n2", tab: "t2")], count: 1)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    await store.receive(\.notificationSyncSucceeded)
    await store.receive(\.notificationSyncSucceeded)
    #expect(calls.value == 2)
    // Acknowledged but not yet in a later snapshot: the overlay still hides
    // them, so showing the tab again finds nothing to read.
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    #expect(calls.value == 2)
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func aReadTheHostAcknowledgesButNeverAppliesIsNotSentAgainOnShow() async {
    let clock = TestClock()
    let calls = LockIsolated(0)
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in calls.withValue { $0 += 1 } }
      // The host says yes but still reports them unread (an id it doesn't know, say).
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: Self.threeNotifications, count: 3)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    await store.receive(\.notificationSyncSucceeded)
    await store.receive(\.notificationSyncSucceeded)
    await clock.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    #expect(calls.value == 2)
    // The view shows the tab again as the unread ids come back: no ssh loop.
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    #expect(calls.value == 2)
    // Clicking it still asks: that's the user's own request.
    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n1"))
    await store.receive(\.notificationSyncSucceeded)
    #expect(calls.value == 3)
    await store.skipInFlightEffects()
  }

  // MARK: - When the host fails.

  @Test(.dependencies) func aFailedReadIsTakenBackAndTheErrorIsRecorded() async {
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in
        throw RemoteKageError.unreachable("Connection refused")
      }
      // No snapshot override: a failed read must not re-poll.
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n1"))
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 2)
    await store.receive(\.notificationSyncFailed)
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n1", "n2", "n3"])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 3)
    let message = RemoteKageError.unreachable("Connection refused").localizedDescription
    #expect(store.state.hostStates[Fixtures.hostID]?.notificationSyncError == message)
    #expect(store.state.lastError == message)
    // The host is still shown as online: only the read failed.
    #expect(store.state.hostStates[Fixtures.hostID]?.status == .online)
    #expect(!store.state.notificationSyncUnsupportedHosts.contains(Fixtures.hostID))
  }

  @Test(.dependencies) func aFailureStopsTheRestOfATabsReadsAndTakesThemAllBack() async {
    let calls = LockIsolated(0)
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in
        calls.withValue { $0 += 1 }
        throw RemoteKageError.unreachable("down")
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.remoteTabShown(Fixtures.selection, tabID: "t1"))
    await store.receive(\.notificationSyncFailed)
    await store.receive(\.notificationSyncFailed)
    #expect(calls.value == 1)
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n1", "n2", "n3"])
  }

  @Test(.dependencies) func aSnapshotFetchedBeforeTheAcknowledgementCannotBringTheDotBack() async {
    let clock = TestClock()
    let fresh = Self.snapshot(notifications: [Self.notification("n2", tab: "t2"), Self.notification("n3")], count: 2)
    let store = TestStore(
      initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3)) {
        // A fetch (generation 3) is in flight when the read is acknowledged.
        $0.fetchGenerations[Fixtures.hostID] = 3
      }
    ) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(60))
        return fresh
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n1"))
    await store.receive(\.notificationSyncSucceeded)
    // The acknowledgement started the re-poll: generation 4.
    #expect(store.state.fetchGenerations[Fixtures.hostID] == 4)

    // The older fetch answers late and still lists n1.
    await store.send(
      .snapshotResponse(
        Fixtures.hostID, .success(Self.snapshot(notifications: Self.threeNotifications, count: 3)), generation: 3))
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n2", "n3"])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 2)

    // A fetch that started after the acknowledgement is the truth, even if it still lists n1
    // (the host did not act on it).
    await store.send(
      .snapshotResponse(
        Fixtures.hostID, .success(Self.snapshot(notifications: Self.threeNotifications, count: 3)), generation: 4))
    #expect(store.state.notificationReads[Fixtures.hostID]?.isEmpty == true)
    #expect(store.state.notifications(for: Fixtures.selection)?.map(\.id) == ["n1", "n2", "n3"])
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func everyFetchGetsANewGeneration() async {
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: [], count: 0))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.remoteKageClient.snapshot = { _ in Self.snapshot(notifications: [], count: 0) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.newTabCreated(Fixtures.key("t1")))
    await store.receive(\.snapshotResponse)
    #expect(store.state.fetchGenerations[Fixtures.hostID] == 1)
    await store.send(.newTabCreated(Fixtures.key("t1")))
    await store.receive(\.snapshotResponse)
    #expect(store.state.fetchGenerations[Fixtures.hostID] == 2)
  }

  // MARK: - An older host.

  @Test(.dependencies) func anOlderHostThatCannotSyncReadsDropsTheReadAndIsRemembered() async {
    let calls = LockIsolated(0)
    let store = TestStore(initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3))) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in
        calls.withValue { $0 += 1 }
        throw RemoteKageError.needsUpdate
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n1"))
    await store.receive(\.notificationSyncFailed)
    #expect(store.state.notificationSyncUnsupportedHosts == [Fixtures.hostID])
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 3)
    #expect(store.state.lastError == RemoteKageError.needsUpdate.localizedDescription)

    // Asking again does not hit the host again and leaves the notifications as they are.
    await store.send(.dismissError)
    await store.send(.notificationsRead(Fixtures.selection, notificationID: "n2"))
    #expect(calls.value == 1)
    #expect(store.state.unreadNotificationCount(for: Fixtures.selection) == 3)
    #expect(store.state.lastError == RemoteKageError.needsUpdate.localizedDescription)
  }

  @Test(.dependencies) func updatingAHostLetsItSyncReadsAgain() async {
    let store = TestStore(
      initialState: onlineState(Self.snapshot(notifications: Self.threeNotifications, count: 3)) {
        $0.notificationSyncUnsupportedHosts = [Fixtures.hostID]
      }
    ) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.remoteKageClient.snapshot = { _ in Self.snapshot(notifications: Self.threeNotifications, count: 3) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.update(.delegate(.hostUpdated(Fixtures.hostID))))
    #expect(store.state.notificationSyncUnsupportedHosts.isEmpty)
  }

  @Test func anOldHostCLIWithoutTheNotificationsCommandNeedsAnUpdate() {
    #expect(
      RemoteKageCommandResult.classify(
        exitCode: 64, stdout: "",
        stderr: "Error: Unexpected argument 'notifications'\nUsage: supacode host <subcommand>")
        == .failure(.needsUpdate))
    #expect(
      RemoteKageCommandResult.classify(exitCode: 1, stdout: "", stderr: "Error: unknown resource: host-notifications")
        == .failure(.needsUpdate))
  }

  // MARK: - Pull request actions.

  @Test(.dependencies) func aPullRequestActionRunsOnTheHostThenRepolls() async {
    let clock = TestClock()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(
      initialState: onlineState(Self.snapshot(notifications: [], count: 0, pullRequest: hostPullRequest))
    ) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(now)
      $0.remoteKageClient.pullRequestCommand = { _, cliPath, worktreeID, action in
        calls.withValue { $0.append("\(cliPath) \(action.rawValue) \(worktreeID)") }
      }
      $0.remoteKageClient.snapshot = { _ in
        try await clock.sleep(for: .seconds(1))
        return Self.snapshot(notifications: [], count: 0, pullRequest: nil)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.pullRequestAction(Fixtures.selection, .merge))
    await store.receive(\.pullRequestActionFinished)
    #expect(
      calls.value == ["/Applications/Kage.app/Contents/Resources/bin/supacode merge \(Fixtures.worktreeID)"])
    await clock.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    #expect(store.state.pullRequest(for: Fixtures.selection) == nil)
  }

  @Test(.dependencies) func actionsThatNeedNoHostSendNothing() async {
    let store = TestStore(
      initialState: onlineState(Self.snapshot(notifications: [], count: 0, pullRequest: hostPullRequest))
    ) {
      RemoteKageFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    // openOnGithub / copy actions run on this Mac (RemoteKagePullRequestActions); the reducer ignores them.
    await store.send(.pullRequestAction(Fixtures.selection, .openOnGithub))
  }

  @Test(.dependencies) func aFailedPullRequestActionSaysWhy() async {
    let store = TestStore(
      initialState: onlineState(Self.snapshot(notifications: [], count: 0, pullRequest: hostPullRequest))
    ) {
      RemoteKageFeature()
    } withDependencies: {
      $0.remoteKageClient.pullRequestCommand = { _, _, _, _ in throw RemoteKageError.needsUpdate }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.pullRequestAction(Fixtures.selection, .close))
    await store.receive(\.pullRequestActionFinished)
    #expect(store.state.lastError == RemoteKageError.needsUpdate.localizedDescription)
  }

  @Test func anOldHostCLIWithoutThePullRequestCommandNeedsAnUpdate() {
    #expect(
      RemoteKageCommandResult.classify(
        exitCode: 64, stdout: "", stderr: "Error: Unexpected argument 'pr'\nUsage: supacode host <subcommand>")
        == .failure(.needsUpdate))
    #expect(
      RemoteKageCommandResult.classify(exitCode: 1, stdout: "", stderr: "Error: unknown resource: host-pull-request")
        == .failure(.needsUpdate))
  }

  // MARK: - The sidebar.

  private func sidebarModel(
    _ snapshot: HostSnapshot,
    reads: [RemoteKageHost.ID: RemoteKageNotificationReads] = [:]
  ) -> RemoteKageSidebarModel {
    RemoteKageSidebarModel.make(
      hosts: [Fixtures.host],
      hostStates: [
        Fixtures.hostID: RemoteKageFeature.HostState(status: .online, lastSnapshot: snapshot, lastUpdated: now)
      ],
      notificationReads: reads
    )
  }

  private func firstWorktree(of model: RemoteKageSidebarModel) -> RemoteKageSidebarModel.Worktree? {
    model.hosts.first?.groups?.first?.repositories.first?.worktrees.first
  }

  @Test func sidebarRowsCarryTheHostsUnreadCount() {
    let model = sidebarModel(Self.snapshot(notifications: Self.threeNotifications, count: 7))
    #expect(firstWorktree(of: model)?.unreadNotificationCount == 7)
    #expect(model.hosts.first?.hasUnreadNotifications == true)
  }

  @Test func anOlderHostOrAnAllReadHostShowsNoDot() {
    let older = sidebarModel(Self.snapshot(notifications: nil, count: nil))
    #expect(firstWorktree(of: older)?.unreadNotificationCount == 0)
    #expect(older.hosts.first?.hasUnreadNotifications == false)
    let quiet = sidebarModel(Self.snapshot(notifications: [], count: 0))
    #expect(quiet.hosts.first?.hasUnreadNotifications == false)
  }

  @Test func pendingReadsLowerTheSidebarCountAndClearTheHostDot() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: Fixtures.worktreeID, scope: .all)
    let snapshot = Self.snapshot(notifications: Self.threeNotifications, count: 3)
    let model = sidebarModel(snapshot, reads: [Fixtures.hostID: reads])
    #expect(firstWorktree(of: model)?.unreadNotificationCount == 0)
    #expect(model.hosts.first?.hasUnreadNotifications == false)
  }

  @Test func theHostDotStaysWhileAnotherNotificationRemains() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: Fixtures.worktreeID, scope: .one("n1"))
    let snapshot = Self.snapshot(notifications: Self.threeNotifications, count: 3)
    let model = sidebarModel(snapshot, reads: [Fixtures.hostID: reads])
    #expect(firstWorktree(of: model)?.unreadNotificationCount == 2)
    #expect(model.hosts.first?.hasUnreadNotifications == true)
  }
}
