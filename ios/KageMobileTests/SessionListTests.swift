import SwiftUI
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionListTests {
  private static let studio = MacSnapshot.made([
    .made(
      "app",
      [
        .made("main", [.made("ask", .awaitingInput), .made("build", .busy), .made("shell"), .made("rest", .idle)]),
        .made("login", [.made("broken", .error)]),
      ]),
    .made("notes", [.made("notes", [.made("list", .idle)])]),
    .made("empty", [.made("quiet", [.made("zsh")])]),
  ])
  private static let mini = MacSnapshot.made(
    "mini", [.made("site", [.made("site", [.made("deploy", .busy), .made("which", .awaitingInput)])])])

  @Test
  func whatNeedsSomebodyStandsOnTopOverAllMacsAndTheOtherSessionsUnderTheirMacAndProject() {
    let list = SessionBench(Self.studio, Self.mini).list
    #expect(list.needing == ["ask", "broken", "which"])
    #expect(list.macs.map(\.name) == ["Studio", "mini"])
    #expect(list.listed == ["Studio/app: build, rest", "Studio/notes: list", "mini/site: deploy"])
    #expect(list.marks["ask"] == .waiting)
    #expect(list.marks["broken"] == .stopped)
  }

  @Test
  func everyChangeBetweenWorkingIdleAndUnreadLeavesTheOrderAsItIs() {
    let states = [
      TabState(activity: .busy, isUnread: false, mark: .working),
      TabState(activity: .idle, isUnread: false, mark: .idle),
      TabState(activity: .idle, isUnread: true, mark: .unread),
      TabState(activity: .busy, isUnread: true, mark: .working),
    ]
    for first in states {
      for second in states {
        for third in states {
          let named = zip(["one", "two", "three"], [first, second, third])
          let tabs = named.map { MacSnapshot.Tab.made($0, $1.activity) }
          let unread = named.filter(\.1.isUnread).map(\.0)
          let list = SessionBench(.made([.made("app", [.made("main", tabs, unread: unread)])])).list
          #expect(list.listed == ["Studio/app: one, two, three"])
          #expect(list.needing == [])
          #expect(["one", "two", "three"].map { list.marks[$0] } == [first.mark, second.mark, third.mark])
        }
      }
    }
  }

  @Test
  func aRowCarriesTheFirstMarkThatHolds() {
    let tabs: [(MacSnapshot.Tab, SessionMark)] = [
      (.made("a", .busy, .awaitingInput), .waiting), (.made("b", .error, .awaitingInput), .waiting),
      (.made("c", .busy, .error), .stopped), (.made("d", .idle, .busy), .working),
      (.made("e", .compacting), .working), (.made("f", .idle), .unread), (.made("g", .unknown("someday")), .unread),
    ]
    let unread = SessionBench(
      .made([.made("app", [.made("main", tabs.map(\.0), unread: tabs.map(\.0.title))])])
    ).list
    for (tab, mark) in tabs { #expect(unread.marks[tab.title] == mark, "\(tab.title)") }
    let read = SessionBench(.made([.made("app", [.made("main", tabs.map(\.0))])])).list
    #expect(read.marks["f"] == .idle)
    #expect(read.marks["g"] == .idle)
    #expect(SessionMark.allCases.map(\.word) == ["Waiting", "Stopped", "Working", nil, nil])
  }

  @Test
  func aWaitingSessionOfAFoldedMacStaysOnTop() {
    var bench = SessionBench(Self.studio, Self.mini)
    bench.state.sessionList.folded = [bench.mac("Studio")]
    #expect(bench.list.needing == ["ask", "broken", "which"])
    #expect(bench.list.listed == ["mini/site: deploy"])
  }

  @Test
  func aTabWithAWaitingAndAWorkingAgentIsListedOnce() {
    let list = SessionBench(.made([.made("app", [.made("main", [.made("both", .busy, .awaitingInput)])])])).list
    #expect(list.needing == ["both"])
    #expect(list.listed == [])
  }

  @Test
  func twoClaudesInOneWorktreeAreTwoRowsInTheOrderOfTheirTabs() {
    let tabs: [MacSnapshot.Tab] = [.made("second", .idle), .made("first", .busy)]
    let list = SessionBench(.made([.made("app", [.made("main", tabs)])])).list
    #expect(list.listed == ["Studio/app: second, first"])
  }

  @Test
  func anAgentThatIsNotClaudeCodeIsNamed() {
    var (codex, both) = (MacSnapshot.Tab.made("codex", .busy), MacSnapshot.Tab.made("both", .busy, .idle))
    codex.agents[0].kind = "codex"
    both.agents[1].kind = "pi"
    let tabs = [.made("claude", .busy), codex, both]
    let list = SessionBench(.made([.made("app", [.made("main", tabs)])])).list
    let rows = list.macs.flatMap(\.shownProjects).flatMap(\.others)
    #expect(rows.map(\.tab.agents) == [nil, "Codex", "Claude Code, Pi"])
  }

  @Test
  func theHeadingOfAProjectGoesWhenItsLastSessionStartsToWaitAndComesBack() {
    let project = { (state: MacSnapshot.Activity) in
      MacSnapshot.made([.made("app", [.made("main", [.made("only", state)])])])
    }
    var bench = SessionBench(project(.busy))
    #expect(bench.list.listed == ["Studio/app: only"])
    bench.reports(project(.awaitingInput))
    #expect(bench.list.listed == [])
    #expect(bench.list.needing == ["only"])
    bench.reports(project(.busy))
    #expect(bench.list.listed == ["Studio/app: only"])
  }

  @Test
  func aRowNamesItsMacOnlyWithSeveralAndItsWorktreeOnlyWhereThatSaysSomething() {
    let one = SessionBench(Self.studio).list
    #expect(one.needsYou.map(\.project) == ["app", "app"])
    #expect(one.needsYou.map(\.worktree) == ["main", "login"])
    #expect(one.needsYou.map(\.mac) == [nil, nil])
    let several = SessionBench(Self.studio, Self.mini).list
    #expect(several.needsYou.map(\.mac) == ["Studio", "Studio", "mini"])
    #expect(several.needsYou.map(\.worktree) == ["main", "login", nil], "a folder has the name of its project")
    let rows = several.macs.flatMap(\.shownProjects).flatMap(\.others)
    #expect(rows.map(\.worktree) == ["main", "main", nil, nil])
  }

  @Test(.timeLimit(.minutes(1)), arguments: [200.0, 320.0])
  func aLongWorktreeIsCutAndItsMacNever(width: Double) async throws {
    let mac = "Somebody's MacBook Pro"
    let texts = DrawnTexts()
    let place = SessionPlace(worktree: "feature/keep-the-projects-list-readable-at-any-size", others: [mac])
    let window = try ShownWindow(texts.watching(place.frame(width: width)))
    try #require(await window.becomes { !texts.all.isEmpty })
    #expect(texts.all.contains { $0.characters == mac.count && !$0.isCut }, "\(texts.all)")
    #expect(texts.all.contains { $0.isCut }, "\(texts.all)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theNameOfAMacIsWholeInARowAtTheLargestTextToo() async throws {
    let mac = "Mac mini in the Office"
    let mini = MacSnapshot.made(
      mac, [.made("storefront-ci-runners", [.made("main", [.made("Runner disk is full again", .awaitingInput)])])])
    let session = try #require(SessionBench(Self.studio, mini).list.needsYou.last)
    let texts = DrawnTexts()
    let list = List { texts.watching(SessionRow(session: session, isOpen: false)) }
    let window = try ShownWindow(list.environment(\.dynamicTypeSize, .accessibility5))
    try #require(await window.becomes { texts.all.count == 4 }, "\(texts.all)")
    #expect(texts.all.last?.characters == mac.count, "\(texts.all)")
    #expect(!texts.all.contains { $0.isCut }, "\(texts.all)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theScreenShowsBothPartsAndTellsEachStateToVoiceOver() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio))
    let reader = AccessibilityClient(app.window)
    for part in ["Needs You", "Waiting for you", "Stopped with an error", "Working", "Idle"] {
      #expect(await reader.finds { $0.contains(part) } != nil, "\(part) is missing: \(reader.labels)")
    }
    #expect(!reader.labels.contains { $0.contains("shell") || $0.contains("zsh") }, "\(reader.labels)")
  }
}

private struct TabState {
  let activity: MacSnapshot.Activity
  let isUnread: Bool
  let mark: SessionMark
}
