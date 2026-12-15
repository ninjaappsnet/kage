import Foundation
import Testing

@testable import KageMobileKit

/// The Mac and the phone run different versions, so one entry the phone can't read costs only that entry.
extension UnreadListTests {
  @Test
  func aMalformedNotificationOrPullRequestIsDroppedAloneAndTheWorktreeStays() throws {
    let (good, missingIsRead, badDate) = (UUID(), UUID(), UUID())
    let snapshot = try MacSnapshot.decode(
      Data(
        """
        {"machineName": "Studio", "repositories": [{"id": "/app", "name": "app", "worktrees": [
          {"id": "/app", "name": "main", "unreadNotificationCount": 4, "tabs": [{"id": "T1", "title": "zsh"}],
           "notifications": [
             {"id": "\(good)", "tabID": "T1", "title": "claude", "body": "Waiting", "createdAt": 20, "isRead": false},
             {"id": "\(missingIsRead)", "title": "claude", "body": "No read state", "createdAt": 21},
             {"id": "not-a-uuid", "title": "claude", "body": "Odd id", "createdAt": 22, "isRead": false},
             {"id": "\(badDate)", "title": "claude", "body": "Odd date", "createdAt": "today", "isRead": false}],
           "pullRequest": {"number": 12, "numberSigil": "#", "title": "Greet", "state": "OPEN", "isDraft": false}},
          {"id": "/app-x", "name": "x", "unreadNotificationCount": 0, "tabs": [], "notifications": [],
           "pullRequest": {"number": 13, "numberSigil": "#", "title": "Other", "state": "OPEN", "isDraft": false,
             "url": "https://example.com/pull/13"}}]}]}
        """.utf8))
    let worktrees = try #require(snapshot.repositories.first).worktrees
    #expect(worktrees.map(\.id) == ["/app", "/app-x"])
    let main = try #require(worktrees.first)
    #expect(main.tabs.map(\.id) == ["T1"])
    #expect(main.news.unreadCount == 4)
    #expect(main.news.notifications.map(\.id) == [good])
    #expect(main.news.pullRequest == nil)
    #expect(worktrees.last?.news.pullRequest?.number == 13)

    var projects = ProjectsFeature.State()
    projects.macs.append(MacConnectionFeature.State(mac: .studio(), snapshot: snapshot))
    let content = UnreadContent(projects)
    #expect(content.macs.first?.items.map(\.id) == [good])
    #expect(content.macs.first?.notes.map(\.text) == ["3 more unread in app · main"])
    #expect(content.olderMacs == [])
  }

  @Test
  func notificationsThatAreNotAListAreNoneAndTheWorktreeStays() throws {
    let snapshot = try MacSnapshot.decode(
      Data(
        """
        {"machineName": "Studio", "repositories": [{"id": "/app", "name": "app", "worktrees": [
          {"id": "/app", "name": "main", "unreadNotificationCount": 1, "tabs": [{"id": "T1", "title": "zsh"}],
           "notifications": {"id": "x"}, "pullRequest": "#12"}]}]}
        """.utf8))
    let main = try #require(snapshot.repositories.first?.worktrees.first)
    #expect(main.tabs.map(\.id) == ["T1"])
    #expect(main.news.unreadCount == 1)
    #expect(main.news.notifications == [])
    #expect(main.news.pullRequest == nil)
  }
}
