import ComposableArchitecture
import SwiftUI
import Testing

@testable import KageMobileKit

/// What the first screen no longer shows, and the ways to it.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ProjectPageTests {
  private static let studio = MacSnapshot.made([
    .made(
      "app",
      [
        .made("main", [.made("ask", .awaitingInput), .made("build", .busy), .made("shell")], branch: "main"),
        .made("Login page", [], branch: "login"),
      ]),
    .made("notes", [.made("notes", [.made("list", .idle)])]),
    .made("quiet", [.made("trunk", [.made("zsh")])]),
  ])
  private static let mini = MacSnapshot.made("mini", [.made("site", [.made("site", [])])])

  @Test
  func allProjectsListsEveryProjectOfEveryMacWithItsSessions() {
    let list = SessionBench(Self.studio, Self.mini).list
    #expect(list.macsWithProjects.map(\.name) == ["Studio", "mini"])
    #expect(list.macsWithProjects.map { $0.projects.map(\.name) } == [["app", "notes", "quiet"], ["site"]])
    #expect(list.macsWithProjects[0].projects.map(\.sessionCount) == ["2 sessions", "1 session", nil])
    #expect(list.projectCount == 4)
  }

  @Test
  func aHeadingSaysHowManyWorktreesItOpens() {
    let projects = SessionBench(Self.studio, Self.mini).list.macs.flatMap(\.projects)
    #expect(projects.map(\.worktrees) == ["2 worktrees", nil, nil, nil])
    #expect(
      projects.map(\.spoken) == [
        "app, show all 2 worktrees", "notes, show project", "quiet, show project", "site, show project",
      ])
  }

  @Test
  func aPageShowsEveryWorktreeWithAllItsTabsAndTheirMarks() throws {
    let bench = SessionBench(Self.studio)
    let page = try #require(bench.page("/app"))
    #expect(page.name == "app")
    #expect(page.mac == "Studio")
    #expect(page.status == nil)
    #expect(page.worktrees.map(\.name) == ["main", "Login page"])
    #expect(page.worktrees.map(\.branch) == [nil, "login"])
    #expect(page.worktrees[0].tabs.map(\.title) == ["ask", "build", "shell"])
    #expect(page.worktrees[0].tabs.map(\.mark) == [.waiting, .working, nil])
    #expect(page.worktrees[0].tabs[0].mark?.word == "Waiting")
    #expect(page.worktrees.map { $0.files?.path } == ["/tree/main", "/tree/Login page"])
  }

  @Test
  func aShellWithAnUnreadNotificationIsMarkedOnItsPageAndNotListedAsASession() throws {
    let bench = SessionBench(.made([.made("app", [.made("main", [.made("zsh")], unread: ["zsh"])])]))
    let page = try #require(bench.page("/app"))
    #expect(page.worktrees[0].tabs.map(\.mark) == [.unread])
    #expect(bench.list.listed == [])
  }

  @Test
  func theMarkOfAWorktreeIsOneRoundedBlock() {
    func corners(_ isFirst: Bool, _ isLast: Bool) -> [Bool] {
      let radii = WorktreeMark.corners(isFirst: isFirst, isLast: isLast)
      return [radii.topLeading, radii.topTrailing, radii.bottomLeading, radii.bottomTrailing].map { $0 > 0 }
    }
    #expect(corners(true, false) == [true, true, false, false])
    #expect(corners(false, false) == [false, false, false, false])
    #expect(corners(false, true) == [false, false, true, true])
    #expect(corners(true, true) == [true, true, true, true])
  }

  @Test
  func withNothingRunningTheScreenSaysSoAndPointsToAllProjects() {
    let quiet = MacSnapshot.made([.made("app", [.made("main", [.made("zsh")])])])
    let rest = "Open a project under All Projects to start Claude there."
    #expect(SessionBench(quiet).list.quiet == "No agent is running on this Mac. \(rest)")
    #expect(SessionBench(quiet, Self.mini).list.quiet == "No agent is running on your Macs. \(rest)")
    var away = SessionBench(quiet, Self.mini)
    away.state.macs[1].phase = .stopped(.notAccepted)
    #expect(away.list.quiet == "No agent is running on the Macs that are connected. \(rest)")
    #expect(SessionBench(Self.studio, Self.mini).list.quiet == nil)
    #expect(SessionBench(.made([])).list.quiet == nil)
    #expect(SessionBench(.made([])).list.macs.map(\.notice) == ["No projects on this Mac yet."])
    #expect(SessionBench(Self.studio, Self.mini).list.macs.map(\.notice) == [nil, "No sessions"])
    let waiting = MacSnapshot.made([.made("app", [.made("main", [.made("ask", .awaitingInput)])])])
    #expect(SessionBench(waiting).list.macs.map(\.notice) == ["No other sessions"])
    #expect(SessionBench(waiting).list.quiet == nil)
  }

  @Test
  func aPageClosesWhenItsProjectGoesAndTheOthersStay() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio)
    let place = ProjectPlace(mac: phone.studio.id, project: "/app")
    let pages: [SessionListPage] = [.allProjects, .project(place)]
    await phone.send(.projects(.sessionList(.pagesChanged(pages))))
    await phone.refresh(studio: Self.studio)
    #expect(phone.state.projects.sessionList.pages == pages)
    var without = Self.studio
    without.repositories.removeFirst()
    await phone.refresh(studio: without)
    #expect(phone.state.projects.sessionList.pages == [.allProjects])
  }

  @Test
  func aPageClosesWhenItsMacIsForgotten() async throws {
    let phone = try await PushSettingsTests.arrived()
    let place = ProjectPlace(mac: phone.studio.id, project: "/app")
    await phone.send(.projects(.sessionList(.pagesChanged([.project(place)]))))
    #expect(phone.state.projects.sessionList.pages == [.project(place)])
    await phone.forget()
    #expect(phone.state.projects.shownMacs.map(\.id) == [phone.mini.id])
    #expect(phone.state.projects.sessionList.pages == [])
  }

  @Test
  func aNotificationInTheUnreadListWhoseTabIsGoneOpensTheProjectsPage() async throws {
    let phone = try NewsPhone()
    await phone.arrive(.unread([MacNews.notification(UUID(), tab: "gone")]))
    await phone.phone.send(.projects(.sessionList(.pagesChanged([.allProjects]))))
    await phone.send(.shownChanged(true))
    await phone.send(.opened(phone.studio, tab: nil))
    #expect(
      phone.projects.sessionList.pages == [.project(ProjectPlace(mac: phone.phone.studio.id, project: "/app"))])
    #expect(phone.projects.unread.worktree == phone.studio)

    await phone.phone.send(.projects(.sessionList(.pagesChanged([]))))
    await phone.send(.shownChanged(true))
    await phone.send(.opened(phone.studio, tab: MacSnapshot.secondTab))
    #expect(phone.projects.sessionList.pages == [], "a tab that is there opens itself and no page")
    #expect(phone.projects.openTab == phone.phone.tab(.second))
  }

  @Test
  func aTappedNotificationOfApplesWhoseTabIsGoneSaysSoOnThePageInFront() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let pages: [SessionListPage] = [.project(ProjectPlace(mac: phone.studio.id, project: "/app"))]
    await phone.send(.projects(.sessionList(.pagesChanged(pages))))
    await phone.push(.opened(PushOpenTests.tap(phone.studio, UUID())))
    await phone.refresh(studio: .studio())
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Can't Open This Notification")
    #expect(phone.state.projects.sessionList.pages == pages)
  }

  @Test(.timeLimit(.minutes(1)))
  func allProjectsAProjectAndNewConversationAreThreeTaps() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio))
    try await app.tap { $0.hasPrefix("All Projects") }
    try await app.tap { $0.hasPrefix("quiet") }
    try await app.tap("New Conversation in trunk")
    #expect(
      await app.window.becomes {
        app.state.projects.chatStart.shown == MacWorktree(mac: app.paired.id, worktree: "/tree/trunk")
      })
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["app, show all 2 worktrees", "notes, show project"])
  func theWholeHeadingOpensThePage(heading: String) async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio))
    try await app.tap(heading)
    let name = heading.split(separator: ",")[0]
    #expect(
      await app.window.becomes {
        app.state.projects.sessionList.pages == [.project(ProjectPlace(mac: app.paired.id, project: "/\(name)"))]
      })
    let reader = AccessibilityClient(app.window)
    let worktree = name == "app" ? "main" : "notes"
    for button in ["New Conversation in", "Files of", "New Tab in"] {
      #expect(await reader.finds("\(button) \(worktree)") != nil, "\(button) isn't in sight: \(reader.labels)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aWorktreeWithoutAPathHasNoFilesAndAddMacStandsAtTheEnd() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("Add Mac") != nil, "\(reader.labels)")
    try await app.openPage()
    #expect(await reader.finds("New Tab in main") != nil, "\(reader.labels)")
    #expect(reader.element("Files of main") == nil)
  }
}
