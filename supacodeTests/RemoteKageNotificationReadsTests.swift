import Foundation
import Testing

@testable import supacode

/// The optimistic read / dismiss overlay a viewer keeps over a host's
/// snapshots, and the command lines that carry the reads to the host.
struct RemoteKageNotificationReadsTests {
  private func notification(_ id: String, tab: String? = "t1") -> HostSnapshot.Notification {
    HostSnapshot.Notification(
      id: id, tabID: tab, title: "Done", body: "Finished", createdAt: 1_000, isRead: false)
  }

  private var listed: [HostSnapshot.Notification] {
    [notification("n1"), notification("n2"), notification("n3")]
  }

  // MARK: - The overlay.

  @Test func withNothingPendingTheSnapshotShowsThrough() {
    let reads = RemoteKageNotificationReads()
    #expect(reads.notifications(listed, worktreeID: "wt") == listed)
    #expect(reads.unreadCount(3, among: listed, worktreeID: "wt") == 3)
    #expect(reads.isEmpty)
  }

  @Test func aPendingReadHidesThatNotificationAndLowersTheCount() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .one("n2"))
    #expect(reads.notifications(listed, worktreeID: "wt").map(\.id) == ["n1", "n3"])
    #expect(reads.unreadCount(3, among: listed, worktreeID: "wt") == 2)
  }

  @Test func aPendingReadOfAllHidesEveryNotificationOfThatWorktreeOnly() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .all)
    #expect(reads.notifications(listed, worktreeID: "wt").isEmpty)
    #expect(reads.unreadCount(25, among: listed, worktreeID: "wt") == 0)
    // Another worktree of the same host is untouched.
    #expect(reads.notifications(listed, worktreeID: "other") == listed)
    #expect(reads.unreadCount(3, among: listed, worktreeID: "other") == 3)
  }

  @Test func theCountOnlyLosesWhatWasHiddenWhenTheHostKeepsMoreThanItLists() {
    // The host lists at most 10 notifications but counts every unseen one.
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .one("n1"))
    #expect(reads.unreadCount(25, among: listed, worktreeID: "wt") == 24)
  }

  @Test func hidingANotificationTheSnapshotNoLongerListsLeavesTheCountAlone() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .one("gone"))
    #expect(reads.unreadCount(3, among: listed, worktreeID: "wt") == 3)
  }

  @Test func theCountNeverGoesBelowZero() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .one("n1"))
    reads.begin(worktreeID: "wt", scope: .one("n2"))
    #expect(reads.unreadCount(1, among: listed, worktreeID: "wt") == 0)
  }

  @Test func discardingARequestRestoresWhatItHid() {
    var reads = RemoteKageNotificationReads()
    let first = reads.begin(worktreeID: "wt", scope: .one("n1"))
    reads.begin(worktreeID: "wt", scope: .one("n2"))
    reads.discard(first)
    #expect(reads.notifications(listed, worktreeID: "wt").map(\.id) == ["n1", "n3"])
    #expect(reads.unreadCount(3, among: listed, worktreeID: "wt") == 2)
  }

  @Test func requestIDsStayUniqueEvenAfterOthersAreGone() {
    var reads = RemoteKageNotificationReads()
    let first = reads.begin(worktreeID: "wt", scope: .all)
    reads.discard(first)
    let second = reads.begin(worktreeID: "wt", scope: .all)
    #expect(first != second)
  }

  // MARK: - When the overlay ends.

  @Test func anAcknowledgedReadStaysUntilAFetchThatStartedAfterItsAcknowledgement() {
    var reads = RemoteKageNotificationReads()
    let id = reads.begin(worktreeID: "wt", scope: .one("n1"))
    // The host acknowledged while fetch 3 was already under way.
    reads.acknowledge(id, afterFetch: 3)
    // That fetch (and any older one) may still carry the notification.
    reads.snapshotApplied(fetchGeneration: 3)
    reads.snapshotApplied(fetchGeneration: 2)
    #expect(reads.notifications(listed, worktreeID: "wt").map(\.id) == ["n2", "n3"])
    // The next fetch started after the acknowledgement: the snapshot is the truth again.
    reads.snapshotApplied(fetchGeneration: 4)
    #expect(reads.isEmpty)
    #expect(reads.notifications(listed, worktreeID: "wt") == listed)
  }

  @Test func aReadTheHostHasNotAcknowledgedYetSurvivesEverySnapshot() {
    var reads = RemoteKageNotificationReads()
    reads.begin(worktreeID: "wt", scope: .one("n1"))
    reads.snapshotApplied(fetchGeneration: 99)
    #expect(reads.notifications(listed, worktreeID: "wt").map(\.id) == ["n2", "n3"])
  }

  @Test func onlyTheReadsAlreadyOutlivedByAFetchEnd() {
    var reads = RemoteKageNotificationReads()
    let early = reads.begin(worktreeID: "wt", scope: .one("n1"))
    let late = reads.begin(worktreeID: "wt", scope: .one("n2"))
    reads.acknowledge(early, afterFetch: 1)
    reads.acknowledge(late, afterFetch: 5)
    reads.snapshotApplied(fetchGeneration: 2)
    #expect(reads.entries.map(\.id) == [late])
  }

  // MARK: - Command lines.

  @Test func readingOneNotificationAsksTheHostCLI() {
    #expect(
      RemoteKageNotificationCommand.arguments(action: .read, worktreeID: "/Users/a b/repo", notificationID: "n-1")
        == ["host", "notifications", "read", "--worktree", "%2FUsers%2Fa%20b%2Frepo", "--id", "n-1"])
  }

  @Test func dismissingAllOfAWorktreesNotificationsOmitsTheID() {
    #expect(
      RemoteKageNotificationCommand.arguments(action: .dismiss, worktreeID: "/Users/a/repo", notificationID: nil)
        == ["host", "notifications", "dismiss", "--worktree", "%2FUsers%2Fa%2Frepo"])
  }
}
