import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// Folded Macs, the chosen workspace and the open pages.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionListChoicesTests {
  private static func studio(_ workspaces: [String] = ["Work", "Home"]) -> MacSnapshot {
    var snapshot = MacSnapshot.made([
      .made("app", [.made("main", [.made("ask", .awaitingInput), .made("build", .busy)])], in: "Work"),
      .made("garden", [.made("beds", [.made("which", .awaitingInput), .made("plan", .idle)])], in: "Home"),
      .made("loose", [.made("ends", [.made("tie", .idle)])]),
    ])
    snapshot.workspaces = workspaces.map { MacSnapshot.Workspace(id: $0, name: $0) }
    return snapshot
  }

  private static var mini: MacSnapshot {
    var snapshot = MacSnapshot.made(
      "mini", [.made("site", [.made("site", [.made("deploy", .busy), .made("broken", .error)])], in: "w-1")])
    snapshot.workspaces = [MacSnapshot.Workspace(id: "w-1", name: "Work")]
    return snapshot
  }

  @Test
  func aFoldedMacSaysHowManySessionsTheFoldHidesAndOnlyWithSeveralMacs() {
    var bench = SessionBench(Self.studio(), Self.mini)
    #expect(bench.list.macs.map(\.canFold) == [true, true])
    #expect(bench.list.macs.map(\.hidden) == [nil, nil])
    bench.state.sessionList.folded = Set(bench.state.macs.ids)
    #expect(bench.list.macs.map(\.hidden) == ["3 sessions", "1 session"])
    #expect(bench.list.listed == [])
    #expect(bench.list.needing == ["ask", "which", "broken"], "a fold hid what needs somebody")

    bench.state.macs.removeLast()
    #expect(bench.list.macs.map(\.canFold) == [false])
    #expect(bench.list.listed.count == 3, "the only Mac stays folded and nothing opens it")
  }

  @Test
  func aFoldedMacWithoutSessionsSaysSoAndAnAwayOneOnlyItsStatus() {
    var bench = SessionBench(.made([.made("app", [.made("main", [.made("ask", .awaitingInput)])])]), Self.mini)
    bench.state.sessionList.folded = Set(bench.state.macs.ids)
    #expect(bench.list.macs.map(\.hidden) == ["No other sessions", "1 session"])
    bench.state.macs[1].phase = .stopped(.notAccepted)
    #expect(bench.list.macs[1].hidden == nil)
    #expect(bench.list.macs[1].status != nil)
  }

  @Test
  func oneWorkspaceShowsOnlyItsProjectsOnEveryMacAndSaysWhatElseNeedsSomebody() {
    var bench = SessionBench(Self.studio(), Self.mini)
    #expect(bench.list.workspaces == ["Work", "Home"])
    #expect(bench.list.needsYouElsewhere == 0)
    bench.state.sessionList.workspace = "Work"
    #expect(bench.list.workspace == "Work")
    #expect(bench.list.needing == ["ask", "broken"])
    #expect(bench.list.needsYouElsewhere == 1)
    #expect(bench.list.listed == ["Studio/app: build", "mini/site: deploy"])
    #expect(bench.list.projectCount == 2)

    bench.state.sessionList.workspace = "Home"
    #expect(bench.list.listed == ["Studio/garden: plan"])
    #expect(bench.list.macs.map(\.name) == ["Studio", "mini"], "every Mac keeps its heading")
    #expect(bench.list.macs[1].notice == "No sessions")
    #expect(bench.list.macsWithProjects.map(\.name) == ["Studio"])
    bench.state.sessionList.workspace = nil
    #expect(bench.list.listed.contains("Studio/loose: tie"))
  }

  @Test
  func aChosenWorkspaceNoMacReportsAnyMoreFallsBackToAll() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio())
    await phone.send(.projects(.sessionList(.workspaceChosen("Home"))))
    #expect(phone.state.projects.sessionList.workspace == "Home")
    await phone.refresh(studio: Self.studio())
    #expect(phone.state.projects.sessionList.workspace == "Home")
    await phone.refresh(studio: Self.studio(["Work"]))
    #expect(phone.state.projects.sessionList.workspace == nil)
  }

  @Test
  func theChoicesAndTheOpenPageOutlastTheAppsLock() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio())
    let place = ProjectPlace(mac: phone.studio.id, project: "/garden")
    for action in [
      SessionListAction.foldChanged(phone.studio.id, isFolded: true), .workspaceChosen("Home"),
      .pagesChanged([.chooseProject, .project(place)]),
    ] {
      await phone.send(.projects(.sessionList(action)))
    }
    let chosen = SessionListState(
      pages: [.chooseProject, .project(place)], folded: [phone.studio.id], workspace: "Home")
    #expect(phone.state.projects.sessionList == chosen)
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.state.root == .locked)
    #expect(phone.state.projects.sessionList == chosen)
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.state.root == .projects)
    #expect(phone.state.projects.sessionList == chosen)
  }

  @Test
  func theAppReadsTheWorkspacesTheMacsOwnTypeWrites() throws {
    let worktree = HostSnapshot.Worktree(id: "/a", name: "main", path: "/a", isMain: true, isPinned: false, tabs: [])
    let project = { (name: String, workspace: String?) in
      HostSnapshot.Repository(
        id: "/\(name)", name: name, rootPath: "/\(name)", workspaceID: workspace, isGitRepository: true,
        worktrees: [worktree])
    }
    let written = HostSnapshot(
      schemaVersion: HostSnapshot.currentSchemaVersion, kageVersion: "9", machineName: "Studio",
      workspaces: [HostSnapshot.Workspace(id: "w-1", name: "Work")],
      repositories: [project("app", "w-1"), project("loose", nil)])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let read = try MacSnapshot.decode(encoder.encode(written))
    #expect(read.workspaces == [MacSnapshot.Workspace(id: "w-1", name: "Work")])
    #expect(read.repositories.map(\.workspaceID) == ["w-1", nil])
    #expect(SessionBench(read).list.workspaces == ["Work"])
  }

  @Test
  func aSnapshotWithoutWorkspacesOffersNoneToChoose() throws {
    let older = #"{"machineName": "Old", "repositories": [{"id": "/a", "name": "app", "worktrees": []}]}"#
    let read = try MacSnapshot.decode(Data(older.utf8))
    #expect(read.workspaces == nil)
    #expect(read.repositories.map(\.workspaceID) == [nil])
    #expect(SessionBench(read).list.workspaces == [])
    #expect(SessionBench(read).list.projectCount == 1)
  }

  @Test
  func eachChoiceChangesOnlyTheListsOwnStateAndStartsNothing() async {
    let bench = SessionBench(Self.studio(), Self.mini)
    let store = TestStore(initialState: bench.state) { ProjectsFeature() }
    let (studio, place) = (bench.mac("Studio"), bench.place("/app"))
    await store.withExhaustivity(.off(showSkippedAssertions: false)) {
      await store.send(.sessionList(.pagesChanged([])))
    }
    await store.send(.sessionList(.foldChanged(studio, isFolded: true))) { $0.sessionList.folded = [studio] }
    await store.send(.sessionList(.foldChanged(studio, isFolded: false))) { $0.sessionList.folded = [] }
    await store.send(.sessionList(.workspaceChosen("Work"))) { $0.sessionList.workspace = "Work" }
    await store.send(.sessionList(.workspaceChosen(nil))) { $0.sessionList.workspace = nil }
    for pages: [SessionListPage] in [[.project(place)], [.chooseProject], [.chooseProject, .project(place)], []] {
      await store.send(.sessionList(.pagesChanged(pages))) { $0.sessionList.pages = pages }
    }
    let results = [
      SearchResult.session(ProjectsFeature.OpenTab(mac: studio, tab: "ask")), .project(place, nil),
      .project(place, MacWorktree(mac: studio, worktree: "/tree/main")),
    ]
    for result in results {
      await store.send(.sessionList(.searchChanged("as"))) { $0.sessionList.search = "as" }
      await store.send(.sessionList(.resultOpened(result))) {
        $0.sessionList.search = nil
        guard case .project(_, let worktree) = result else { return }
        $0.sessionList.pages = [.project(place)]
        $0.sessionList.shownWorktree = worktree
      }
    }
    await store.finish()
  }

  @Test
  func whatTheListDoesByItselfChangesOnlyItsOwnState() async {
    let bench = SessionBench(Self.studio(), Self.mini)
    let place = bench.place("/app")
    let list = TestStore(initialState: bench.state) { SessionListPresenter() }
    let worktree = MacWorktree(mac: place.mac, worktree: "/tree/main")

    await list.send(.unread(.opened(worktree, tab: nil)))
    var marked = bench.state
    marked.unread.worktree = worktree
    let opening = TestStore(initialState: marked) { SessionListPresenter() }
    await opening.send(.unread(.opened(worktree, tab: nil))) { $0.sessionList.pages = [.project(place)] }

    for change in [Change.projectGone, .macForgotten] {
      var state = bench.state
      state.sessionList = SessionListState(pages: [.allProjects, .project(place)], workspace: "Home")
      change.apply(to: &state, place)
      let store = TestStore(initialState: state) { SessionListPresenter() }
      await store.send(.onScreenChanged(true)) {
        $0.sessionList.pages = [.allProjects]
        if change == .macForgotten { $0.sessionList.workspace = nil }
      }
      await store.finish()
    }
  }

  private enum Change {
    case projectGone
    case macForgotten

    func apply(to state: inout ProjectsFeature.State, _ place: ProjectPlace) {
      switch self {
      case .projectGone: state.macs[id: place.mac]?.snapshot?.repositories.removeAll { $0.id == place.project }
      case .macForgotten: state.macs[id: place.mac]?.isForgotten = true
      }
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func theMenuNamesEveryWorkspaceAndTheChosenOneStandsUnderTheTitle() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio()))
    let reader = AccessibilityClient(app.window)
    let item = try #require(await reader.barMenuItem("Home", inMenuOf: "Workspace"), "\(reader.labels)")
    item.performWithSender(nil, target: nil)
    #expect(await app.window.becomes { app.state.projects.sessionList.workspace == "Home" })
    try await app.tap("1 more in other workspaces")
    #expect(await app.window.becomes { app.state.projects.sessionList.workspace == nil })
  }
}
