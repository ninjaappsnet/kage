import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// The subagents in a session's row: the count in its grey line, and the names a tap opens below it.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionSubagentsTests {
  private static let names = ["Check the menu at every width", "Read the notes on focus order", "Take pictures"]
  private static let mini = MacSnapshot.made("mini", [.made("site", [.made("site", [.made("deploy", .busy)])])])

  private static func studio(
    _ named: [String?]? = names, _ activity: MacSnapshot.Activity = .busy
  ) -> MacSnapshot {
    var tab = MacSnapshot.Tab.made("menu", activity)
    tab.subagents = named.map { .init($0) }
    return .made([
      .made("app", [.made("main", [.made("first", .idle), tab, .made("last", .busy)]), .made("login", [])])
    ])
  }

  private static func line(_ named: [String?]?) -> SubagentLine? { SubagentLine(named.map { .init($0) }) }

  // MARK: The count

  @Test
  func theCountSaysHowManyAndNothingWhereNoneWorkOrNobodyCanTell() {
    let counts = [1, 2, 3, 12].map { Self.line(Array(repeating: "Look", count: $0))?.words }
    #expect(counts == ["1 subagent", "2 subagents", "3 subagents", "12 subagents"])
    #expect(Self.line([]) == nil)
    #expect(Self.line(nil) == nil)
  }

  @Test
  func theFirstScreenAndThePageCarryTheSameLine() throws {
    for activity in [MacSnapshot.Activity.busy, .idle, .awaitingInput, .error] {
      let bench = SessionBench(Self.studio(Self.names, activity), Self.mini)
      let sessions = bench.list.macs.flatMap(\.projects).flatMap(\.sessions)
      #expect(sessions.map(\.tab.subagents?.words) == [nil, "3 subagents", nil, nil], "\(activity)")
      let page = try #require(bench.page("/app"))
      #expect(page.worktrees[0].tabs.map(\.subagents?.words) == [nil, "3 subagents", nil], "\(activity)")
    }
  }

  @Test
  func subagentsMoveNoRowChangeNoMarkAndAreNoSessions() {
    for activity in [MacSnapshot.Activity.busy, .idle, .awaitingInput, .error, .compacting] {
      let (with, without) = (SessionBench(Self.studio(Self.names, activity)), SessionBench(Self.studio(nil, activity)))
      #expect(with.list.macs.flatMap(\.projects).flatMap(\.sessions).contains { $0.tab.subagents != nil })
      #expect(with.list.listed == without.list.listed)
      #expect(with.list.needing == without.list.needing)
      #expect(with.list.marks == without.list.marks)
      #expect(with.list.macs.flatMap(\.projects).map(\.sessionCount) == ["3 sessions"])
      #expect(with.page("/app")?.worktrees[0].tabs.map(\.mark) == without.page("/app")?.worktrees[0].tabs.map(\.mark))
    }
  }

  @Test
  func aTabWithoutAnAgentAndAMacThatIsAwayClaimNothing() {
    var shell = MacSnapshot.Tab.made("shell")
    shell.subagents = .init(Self.names)
    let page = SessionBench(.made([.made("app", [.made("main", [shell], unread: ["shell"])])])).page("/app")
    #expect(page?.worktrees[0].tabs.map(\.mark) == [.unread])
    #expect(page?.worktrees[0].tabs.map(\.subagents) == [nil])

    var bench = SessionBench(Self.studio())
    #expect(bench.page("/app")?.worktrees[0].tabs[1].subagents != nil)
    bench.state.macs[0].phase = .stopped(.notAccepted)
    #expect(bench.page("/app")?.worktrees[0].tabs.count == 3)
    #expect(bench.page("/app")?.worktrees[0].tabs[1].subagents == nil)
  }

  @Test
  func theAppReadsWhatTheMacsOwnTypeWritesAndAnOlderKageSaysNothing() throws {
    let tab = { (id: String, subagents: DeviceSubagents?) in
      HostSnapshot.Tab(
        id: id, title: id, isFocused: false, surfaceID: id, zmxSession: nil,
        agents: [HostSnapshot.Agent(kind: "claude", activity: "busy")], subagents: subagents)
    }
    let tabs = [
      tab("many", DeviceSubagents(["Look", nil, "Read"])), tab("none", DeviceSubagents([])), tab("old", nil),
    ]
    let worktree = HostSnapshot.Worktree(id: "/a", name: "main", path: "/a", isMain: true, isPinned: false, tabs: tabs)
    let project = HostSnapshot.Repository(
      id: "/app", name: "app", rootPath: "/app", workspaceID: nil, isGitRepository: true, worktrees: [worktree])
    let written = HostSnapshot(
      schemaVersion: HostSnapshot.currentSchemaVersion, kageVersion: "9", machineName: "Studio", workspaces: [],
      repositories: [project])
    let read = try MacSnapshot.decode(JSONEncoder().encode(written))
    let subagents = read.repositories[0].worktrees[0].tabs.map(\.subagents)
    #expect(subagents.map { $0?.count } == [3, 0, nil])
    #expect(subagents.map { $0?.descriptions } == [["Look", "Read"], [], nil])
    let page = SessionBench(read).page("/app")
    #expect(page?.worktrees[0].tabs.map(\.subagents?.words) == ["3 subagents", nil, nil])
  }

  // MARK: The names

  @Test
  func atMostThreeNamesInTheMacsOrderAndMoreCountsEveryoneNotNamed() {
    let cases = [
      Naming(["a"], ["a"], nil), Naming(["b", "a", "c"], ["b", "a", "c"], nil),
      Naming(["b", "a", "c", "d"], ["b", "a", "c"], "and 1 more"),
      Naming(["a", "b", "c", "d", "e"], ["a", "b", "c"], "and 2 more"),
      Naming(["a", nil, nil], ["a"], "and 2 more"), Naming([nil, "b"], ["b"], "and 1 more"),
      Naming(["a", "", "  \n"], ["a"], "and 2 more"), Naming([nil, nil], [], nil), Naming(["", " "], [], nil),
    ]
    for naming in cases {
      let line = Self.line(naming.sent)
      #expect(line?.names == naming.names, "\(naming)")
      #expect(line?.more == naming.more, "\(naming)")
      #expect(line?.count == naming.sent.count, "\(naming)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [DynamicTypeSize.large, .accessibility1, .accessibility5])
  func aLongNameTakesTwoLinesAtAccessibilitySizesThreeAndIsCut(size: DynamicTypeSize) async throws {
    let long = String(repeating: "Compare the totals of every coupon ", count: 5) + "again"
    let line = try #require(Self.line([long, "Read", nil]))
    let texts = DrawnTexts()
    let names = SubagentNames(line: line).frame(width: 300).dynamicTypeSize(size)
    let window = try ShownWindow(texts.watching(names))
    try #require(await window.becomes { texts.all.count == 3 })
    #expect(texts.all.map(\.rows.count) == [size.isAccessibilitySize ? 3 : 2, 1, 1], "\(texts.all)")
    #expect(texts.all.map(\.isCut) == [true, false, false], "\(texts.all)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [220.0, 320.0])
  func theBranchAndTheMacsNameGiveWayAndTheCountIsNeverCut(width: Double) async throws {
    let line = try #require(Self.line(Array(repeating: "Look", count: 12)))
    let branch = "feature/keep-the-projects-list-readable-at-any-size"
    for (worktree, others) in [(branch, []), (branch, ["Somebody's MacBook Pro"]), (nil, ["Somebody's MacBook Pro"])] {
      let texts = DrawnTexts()
      let place = SessionPlace(worktree: worktree, others: others, subagents: line)
      let window = try ShownWindow(texts.watching(place.frame(width: width)))
      try #require(await window.becomes { !texts.all.isEmpty })
      let count = texts.all.filter { $0.characters == line.words.count }
      #expect(count.map(\.isCut) == [false], "\(others) at \(width): \(texts.all)")
      let rows = texts.all.flatMap(\.rows)
      #expect(rows.allSatisfy { $0.minX >= -0.5 && $0.maxX <= width + 0.5 }, "\(others) at \(width): \(texts.all)")
    }
  }

  @Test
  func aRowWithAGreyLineIsAsHighWithACountAsWithout() throws {
    let long = "feature/keep-the-projects-list-readable-at-any-size"
    let places: [(String?, [String])] = [
      ("main", []), (long, []), ("main", ["Studio"]), (long, ["Somebody's MacBook Pro"]),
      (nil, ["Codex", "Somebody's MacBook Pro"]), (long, ["Claude Code, Codex", "Somebody's MacBook Pro"]),
    ]
    for size in DynamicTypeSize.allCases where !size.isAccessibilitySize {
      for width in [160.0, 220, 300, 600] {
        for (worktree, others) in places {
          let heights = [nil, Self.line(Self.names)].map { line in
            let place = SessionPlace(worktree: worktree, others: others, subagents: line).dynamicTypeSize(size)
            return UIHostingController(rootView: place).sizeThatFits(in: CGSize(width: width, height: 10_000)).height
          }
          #expect(abs(heights[0] - heights[1]) < 0.5, "\(size) \(width) \(String(describing: worktree)) \(others)")
        }
      }
    }
  }

  // MARK: Opening and closing

  @Test
  func aTapOpensTheNamesTheNextClosesThemAndNothingElseChanges() async {
    var bench = SessionBench(Self.studio(), Self.mini)
    bench.state.sessionList.pages = [.project(bench.place("/app"))]
    let first = SubagentsRow(tab: bench.tab("menu"), page: nil)
    let page = SubagentsRow(tab: bench.tab("menu"), page: bench.place("/app"))
    let store = await Self.quietStore(bench)
    await store.send(.sessionList(.subagentsTapped(first))) { $0.sessionList.openSubagents = [first] }
    await store.send(.sessionList(.subagentsTapped(page))) { $0.sessionList.openSubagents = [first, page] }
    await store.send(.sessionList(.subagentsTapped(first))) { $0.sessionList.openSubagents = [page] }
    await store.send(.sessionList(.subagentsTapped(page))) { $0.sessionList.openSubagents = [] }
    await store.finish()
  }

  @Test
  func whereNoNameComesNothingOpens() async {
    for named in [[nil, nil], [], nil] as [[String?]?] {
      let bench = SessionBench(Self.studio(named))
      let store = await Self.quietStore(bench)
      await store.send(.sessionList(.subagentsTapped(SubagentsRow(tab: bench.tab("menu"), page: nil))))
      await store.finish()
    }
  }

  @Test
  func anOpenRowStaysOpenThroughEverySnapshotAndItsNamesChangeInPlace() async throws {
    let phone = try await opened()
    let row = SubagentsRow(tab: phone.menu, page: nil)
    let changes: [([String?], MacSnapshot.Activity)] = [
      (Self.names, .busy), (["Other"], .busy), (["Other", "Second"], .awaitingInput), (["Other"], .error),
      ([nil], .idle), (["Back"], .busy),
    ]
    for (named, activity) in changes {
      await phone.refresh(studio: Self.studio(named, activity))
      #expect(phone.state.projects.sessionList.openSubagents == [row], "\(named) \(activity)")
      #expect(phone.state.projects.subagents(in: row)?.names == named.compactMap(\.self))
    }
  }

  @Test
  func aRowClosesWhenItsCountOrItsSessionGoesAndStaysClosedWhenTheyComeBack() async throws {
    var other = Self.studio()
    other.repositories[0].worktrees[0].tabs.remove(at: 1)
    var ended = Self.studio()
    ended.repositories[0].worktrees[0].tabs[1].agents = []
    for gone in [Self.studio([]), Self.studio(nil), other, ended, .made([])] {
      let phone = try await opened()
      await phone.refresh(studio: gone)
      #expect(phone.state.projects.sessionList.openSubagents == [])
      await phone.refresh(studio: Self.studio())
      #expect(phone.state.projects.sessionList.openSubagents == [])
    }
  }

  @Test
  func leavingTheAppClosesEveryRow() async throws {
    let phone = try await opened()
    await phone.send(.scenePhaseChanged(.inactive))
    #expect(phone.state.projects.sessionList.openSubagents.count == 1, "Control Center isn't leaving the app")
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.state.projects.sessionList.openSubagents == [])
  }

  @Test
  func aRowOnAPageClosesWithItsPageAndOneOfTheOtherWorkspaceWithItsList() async throws {
    let phone = try await opened()
    let place = ProjectPlace(mac: phone.studio.id, project: "/app")
    let (first, page) = (SubagentsRow(tab: phone.menu, page: nil), SubagentsRow(tab: phone.menu, page: place))
    await phone.send(.projects(.sessionList(.pagesChanged([.allProjects, .project(place)]))))
    await phone.send(.projects(.sessionList(.subagentsTapped(page))))
    #expect(phone.state.projects.sessionList.openSubagents == [first, page])
    await phone.send(.projects(.sessionList(.pagesChanged([.allProjects]))))
    #expect(phone.state.projects.sessionList.openSubagents == [first])

    var bench = SessionBench(Self.studio(), Self.mini)
    bench.state.macs[0].snapshot?.workspaces = ["Work", "Home"].map { MacSnapshot.Workspace(id: $0, name: $0) }
    bench.state.macs[0].snapshot?.repositories[0].workspaceID = "Work"
    let row = SubagentsRow(tab: bench.tab("menu"), page: nil)
    bench.state.sessionList.openSubagents = [row]
    let store = TestStore(initialState: bench.state) { SessionListPresenter() }
    await store.send(.sessionList(.foldChanged(row.tab.mac, isFolded: true))) {
      $0.sessionList.folded = [row.tab.mac]
    }
    await store.send(.sessionList(.workspaceChosen("Work"))) { $0.sessionList.workspace = "Work" }
    await store.send(.sessionList(.workspaceChosen("Home"))) {
      $0.sessionList.workspace = "Home"
      $0.sessionList.openSubagents = []
    }
  }

  // MARK: The row

  @Test(.timeLimit(.minutes(1)))
  func voiceOverReadsTheCountAndOnceOpenEachNameWholeAndNothingIsALink() async throws {
    let long = "Open https://example.com and compare " + String(repeating: "every coupon ", count: 10) + "again"
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio([long, "**Read** [this](https://example.com)", "Look", nil])))
    let reader = AccessibilityClient(app.window)
    for page in [false, true] {
      if page { try await app.openPage() }
      #expect(await reader.finds { $0.contains("4 subagents") } != nil, "\(reader.labels)")
      #expect(!reader.labels.contains { $0.contains(long) }, "\(reader.labels)")
      #expect(await reader.act("Show Subagents"), "\(reader.labels)")
      for text in [long, "**Read** [this](https://example.com)", "Look", "and 1 more"] {
        #expect(await reader.finds { $0.contains(text) } != nil, "\(text) isn't read: \(reader.labels)")
      }
      #expect(reader.links == [])
      #expect(app.state.projects.openTab == nil)
      #expect(await reader.act("Hide Subagents"), "\(reader.labels)")
      #expect(await app.window.becomes { !reader.labels.contains { $0.contains("and 1 more") } })
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func activatingTheCountOpensAndClosesTheNamesAndLeavesTheSessionClosed() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio(["Look", "Read"])))
    let reader = AccessibilityClient(app.window)
    for isOpen in [true, false] {
      let count = await reader.finds("2 subagents")
      #expect(count?.accessibilityTraits.contains(.button) == true, "nothing says that the count can be activated")
      #expect(count?.accessibilityActivate() == true, "\(reader.labels)")
      #expect(await app.window.becomes { reader.labels.contains("Look") == isOpen }, "\(reader.labels)")
      #expect(app.state.projects.openTab == nil)
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aCountWithoutNamesOffersNothingToOpen() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio([nil, nil])))
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds { $0.contains("2 subagents") } != nil, "\(reader.labels)")
    #expect(!reader.actions.contains("Show Subagents"), "\(reader.actions)")
    #expect(await reader.finds("2 subagents")?.accessibilityTraits.contains(.button) == false)
  }

  /// The whole feature, after what its first action makes of a state no app made.
  private static func quietStore(_ bench: SessionBench) async -> TestStoreOf<ProjectsFeature> {
    let store = TestStore(initialState: bench.state) { ProjectsFeature() }
    await store.withExhaustivity(.off(showSkippedAssertions: false)) {
      await store.send(.sessionList(.pagesChanged(bench.state.sessionList.pages)))
    }
    return store
  }

  /// The first screen of the whole app with one row's names open.
  private func opened() async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio())
    let row = SubagentsRow(tab: phone.menu, page: nil)
    await phone.send(.projects(.sessionList(.subagentsTapped(row))))
    #expect(phone.state.projects.sessionList.openSubagents == [row])
    return phone
  }
}

private struct Naming {
  let sent: [String?]
  let names: [String]
  let more: String?

  init(_ sent: [String?], _ names: [String], _ more: String?) {
    (self.sent, self.names, self.more) = (sent, names, more)
  }
}

extension TypingPhone {
  fileprivate var menu: ProjectsFeature.OpenTab { ProjectsFeature.OpenTab(mac: studio.id, tab: "menu") }
}

extension SessionBench {
  fileprivate func tab(_ title: String, on mac: String = "Studio") -> ProjectsFeature.OpenTab {
    ProjectsFeature.OpenTab(mac: self.mac(mac), tab: title)
  }
}
