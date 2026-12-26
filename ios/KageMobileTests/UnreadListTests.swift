import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct UnreadListTests {
  private static let ids = (0..<12).map { _ in UUID() }

  private static func report(_ worktrees: String) throws -> MacSnapshot {
    try MacSnapshot.decode(Data(#"{"machineName": "Studio", "repositories": \#(worktrees)}"#.utf8))
  }

  private static func projects(_ snapshot: MacSnapshot?) -> ProjectsFeature.State {
    var projects = ProjectsFeature.State()
    projects.macs.append(MacConnectionFeature.State(mac: .studio(), snapshot: snapshot))
    return projects
  }

  private static func unread(_ snapshot: MacSnapshot) -> UnreadContent { UnreadContent(projects(snapshot)) }

  private static func sessions(_ snapshot: MacSnapshot?) -> MacSessions? {
    SessionListContent(projects(snapshot)).macs.first
  }

  @Test
  func everyUnreadNotificationIsListedNewestFirstWithItsProjectWorktreeAndTab() throws {
    let (first, second, third, read, plain) = (Self.ids[0], Self.ids[1], Self.ids[2], Self.ids[3], Self.ids[4])
    let snapshot = try Self.report(
      """
      [{"id": "/app", "name": "app", "worktrees": [
         {"id": "/app", "name": "main", "unreadNotificationCount": 2, "tabs": [{"id": "T1", "title": "fix login"}],
          "notifications": [
           {"id": "\(second)", "tabID": "T1", "title": "claude", "body": "Waiting", "createdAt": 20, "isRead": false},
           {"id": "\(read)", "tabID": "T1", "title": "claude", "body": "Old", "createdAt": 25, "isRead": true},
           {"id": "\(first)", "tabID": "T9", "title": "codex", "body": "Done", "createdAt": 10, "isRead": false}]},
         {"id": "/app-x", "name": "x", "unreadNotificationCount": 1, "tabs": [{"id": "T2", "title": "zsh"}],
          "notifications": [
           {"id": "\(third)", "tabID": "T2", "title": "Build", "body": "", "createdAt": 30.5, "isRead": false}]}]},
       {"id": "folder:/n", "name": "notes", "worktrees": [
         {"id": "folder:/n", "name": "notes", "unreadNotificationCount": 1, "tabs": [], "notifications": [
           {"id": "\(plain)", "title": "", "body": "Bell", "createdAt": 15, "isRead": false}]}]}]
      """)
    let content = Self.unread(snapshot)
    let items = try #require(content.macs.first).items
    #expect(content.macs.map(\.name) == ["Studio"])
    #expect(items.map(\.id) == [third, second, plain, first])
    #expect(items.map(\.title) == ["Build", "Claude Code", "Terminal", "Codex"])
    #expect(items.map(\.body) == ["", "Waiting", "Bell", "Done"])
    #expect(
      items.map(\.source) == [
        "app · x · zsh", "app · main · fix login", "notes", "app · main · its tab is closed",
      ])
    #expect(items.map(\.createdAt.timeIntervalSince1970) == [30.5, 20, 15, 10])
    #expect(content.count == 4)
    #expect(content.summary == "4 unread notifications")
    #expect(content.macs.first?.notes == [])
  }

  @Test
  func aWorktreeWithMoreUnreadThanTheSnapshotListsSaysHowManyMore() throws {
    let listed = Self.ids.prefix(10).enumerated().map { MacNews.notification($1, at: Double($0)) }
    let whole = MacSnapshot.studio().answer(["/app": .unread(listed, count: 14)])
    let content = Self.unread(try MacSnapshot.decode(whole.output))
    #expect(content.macs.first?.items.count == 10)
    #expect(content.macs.first?.notes.map(\.text) == ["4 more unread in app · main"])
    #expect(content.count == 14)

    let onlyCounted = MacSnapshot.studio().answer(["/app": .unread([], count: 3)])
    let pruned = Self.unread(try MacSnapshot.decode(onlyCounted.output))
    #expect(pruned.macs.first?.notes.map(\.text) == ["3 more unread in app · main"])
    #expect(pruned.count == 3)

    let nothing = Self.unread(try MacSnapshot.decode(MacSnapshot.studio().answer(["/app": .nothing]).output))
    #expect(nothing.macs == [])
    #expect(nothing.count == 0)
    #expect(nothing.olderMacs == [])
  }

  @Test
  func aMacTooOldToReportUnreadNotificationsIsToBeUpdatedAndNotTakenForOneWithNothingUnread() async throws {
    let snapshot = try MacSnapshot.decode(MacSnapshot.studio().answer.output)
    #expect(Self.unread(snapshot).olderMacs == ["Studio"])
    #expect(Self.sessions(snapshot)?.reportsNews == false)
    #expect(Self.sessions(nil)?.reportsNews == true, "nothing is known of this Mac yet")

    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    #expect(await reader.finds(OlderMacNotice.text) != nil, "\(reader.labels)")
  }

  @Test
  func openingANotificationShowsItsTabOrItsWorktreeWhenTheTabIsGone() async throws {
    let phone = try NewsPhone()
    let news = MacNews.unread([
      MacNews.notification(Self.ids[0], tab: MacSnapshot.secondTab, at: 2),
      MacNews.notification(Self.ids[1], tab: "gone"),
      MacNews.notification(Self.ids[2], tab: nil, at: 0),
    ])
    await phone.arrive(news)
    let items = try #require(phone.unread.macs.first).items
    try #require(items.count == 3)

    await phone.send(.shownChanged(true))
    #expect(phone.projects.unread.isShown)
    await phone.send(.opened(items[0].place, tab: items[0].tab))
    #expect(phone.projects.openTab == phone.phone.tab(.second))
    #expect(phone.projects.unread.isShown == false)
    #expect(phone.projects.unread.worktree == nil)

    for item in items.dropFirst() {
      await phone.send(.shownChanged(true))
      await phone.send(.opened(item.place, tab: item.tab))
      #expect(phone.projects.openTab == nil)
      #expect(phone.projects.unread.isShown == false)
      #expect(phone.projects.unread.worktree == phone.studio)
    }
    await phone.phone.show(.first)
    #expect(phone.projects.unread.worktree == nil, "the worktree stays marked though a tab was opened")
    #expect(phone.typing.requests == [], "opening marks it read")
    #expect(phone.ids.count == 3)
  }

  @Test
  func aTabThatClosedAfterTheListWasDrawnIsNotOpened() async throws {
    let phone = try NewsPhone()
    await phone.arrive(.unread([MacNews.notification(Self.ids[0])]))
    await phone.send(.opened(phone.studio, tab: "just closed"))
    #expect(phone.projects.openTab == nil)
    #expect(phone.projects.unread.worktree == phone.studio)
  }

  @Test(.timeLimit(.minutes(2)))
  func throughTheMacsGateTheListFollowsWhatItsKageReports() async throws {
    let paired = try await PairedPhone.paired()
    let news = [
      MacNews.notification(Self.ids[5], tab: nil, title: "codex", at: 5), MacNews.notification(Self.ids[6], at: 9),
    ]
    let worktree = try BenchWorktree(paired.bench, .unread(news, count: 5))
    defer { worktree.remove() }
    let phone = try LivePhone(paired)
    let mine = { phone.unread.macs.flatMap(\.items).filter { $0.place.worktree == worktree.id } }
    #expect(await phone.becomes { mine().map(\.id) == [Self.ids[6], Self.ids[5]] })
    #expect(mine().map(\.title) == ["Claude Code", "Codex"])
    #expect(phone.unread.macs.first?.notes.contains { $0.text == "3 more unread in app · \(worktree.name)" } == true)
    await phone.leave()
  }
}

extension LivePhone {
  var unread: UnreadContent { store.withState { UnreadContent($0.projects) } }
}
