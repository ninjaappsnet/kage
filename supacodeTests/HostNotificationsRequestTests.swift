import Dependencies
import Foundation
import Testing

@testable import supacode

// MARK: - The host's `host-notifications` request.

struct HostNotificationsRequestTests {
  private let notificationID = UUID(5)

  @Test func readAndDismissNameTheNotification() {
    #expect(
      HostNotificationsRequest.parse([
        "action": "read", "worktreeID": "/tmp/repo/feature", "notificationID": notificationID.uuidString,
      ]) == .success(.read(worktreeID: "/tmp/repo/feature", notificationID: notificationID)))
    #expect(
      HostNotificationsRequest.parse([
        "action": "dismiss", "worktreeID": "/tmp/repo/feature", "notificationID": notificationID.uuidString,
      ]) == .success(.dismiss(worktreeID: "/tmp/repo/feature", notificationID: notificationID)))
  }

  @Test func withoutANotificationIDTheWholeWorktreeIsMeant() {
    #expect(
      HostNotificationsRequest.parse(["action": "read", "worktreeID": "/tmp/repo/feature"])
        == .success(.read(worktreeID: "/tmp/repo/feature", notificationID: nil)))
    #expect(
      HostNotificationsRequest.parse(["action": "dismiss", "worktreeID": "/tmp/repo/feature", "notificationID": " "])
        == .success(.dismiss(worktreeID: "/tmp/repo/feature", notificationID: nil)))
  }

  @Test func theWorktreeIDIsDecodedAsTheCLIEncodesIt() {
    #expect(
      HostNotificationsRequest.parse(["action": "read", "worktreeID": "%2Ftmp%2Frepo%2Ffeature"])
        == .success(.read(worktreeID: "/tmp/repo/feature", notificationID: nil)))
  }

  @Test func malformedRequestsAreRefusedWithAReason() {
    #expect(HostNotificationsRequest.parse(["action": "read"]) == .failure(.missing("worktreeID")))
    #expect(
      HostNotificationsRequest.parse(["action": "dismiss", "worktreeID": " "]) == .failure(.missing("worktreeID")))
    #expect(
      HostNotificationsRequest.parse(["action": "read", "worktreeID": "/w", "notificationID": "nope"])
        == .failure(.invalidNotificationID("nope")))
    #expect(HostNotificationsRequest.parse(["action": "fly", "worktreeID": "/w"]) == .failure(.unknownAction("fly")))
    #expect(HostNotificationsRequest.parse([:]) == .failure(.unknownAction("")))
  }

  @Test func failuresReadAsSentences() {
    #expect(HostNotificationsRequest.Failure.missing("worktreeID").message == "Missing worktreeID.")
    #expect(HostNotificationsRequest.Failure.invalidNotificationID("x").message == "x is not a notification UUID.")
    #expect(HostNotificationsRequest.Failure.unknownAction("fly").message == "Unknown notifications action \"fly\".")
  }
}
