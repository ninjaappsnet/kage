import XCTest

/// The first screen, run by list-taps.sh in the contract folder.
@MainActor
final class SessionListUITests: SessionListTestCase {
  func testASessionThatNeedsSomebodyOpensWithOneTap() {
    XCTAssertTrue(app.staticTexts["Needs You"].exists, "nothing says what needs you")
    let row = app.staticTexts[waiting].firstMatch
    XCTAssertTrue(row.isHittable, "it isn't in sight")
    row.tap()
    XCTAssertTrue(isOpen(waiting), "one tap didn't open it")
  }

  func testANewConversationInAProjectWithoutASessionTakesThreeTaps() {
    open("All ")
    open("ghostty")
    tap(app.buttons["New Conversation in main"].firstMatch)
    XCTAssertTrue(
      app.staticTexts.matching(startsWith("Claude starts here on Mac Studio")).firstMatch.waitForExistence(timeout: 10),
      "three taps didn't open a new conversation")
  }

  func testClosingATabFromAProjectsPageAsksOnThatPage() {
    openKage()
    app.staticTexts["zsh"].firstMatch.press(forDuration: 1.2)
    tapClose()
    XCTAssertTrue(app.alerts["Close zsh?"].waitForExistence(timeout: 10), "no question after the long press")
    app.alerts.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
    for _ in 0..<2 where !app.buttons["Close Tab"].firstMatch.exists {
      app.cells.containing(.staticText, identifier: "zsh").firstMatch.swipeLeft(velocity: .slow)
      _ = app.buttons["Close Tab"].firstMatch.waitForExistence(timeout: 5)
    }
    tapClose()
    XCTAssertTrue(app.alerts["Close zsh?"].waitForExistence(timeout: 10), "no question after the swipe")
    app.alerts.buttons["Close Tab"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["zsh"].firstMatch.waitForNonExistence(timeout: 60), "the tab is still listed")
    XCTAssertTrue(app.navigationBars["kage"].exists, "the page closed")
  }

  func testANewTabThatFailsIsToldOnTheProjectsPage() throws {
    try "Made to fail.".write(to: failNewTab, atomically: true, encoding: .utf8)
    openKage()
    tap(app.buttons["New Tab in main"].firstMatch)
    tap(app.buttons["Shell"].firstMatch)
    XCTAssertTrue(app.alerts["Couldn't Open a New Tab"].waitForExistence(timeout: 60), "the failure isn't told")
    app.alerts.buttons["OK"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["kage"].exists, "the page closed")
  }

  func testANotificationWhoseTabIsGoneOpensItsWorktree() {
    openTheMarkedWorktree()
    sleep(1)
    let first = app.cells.containing(startsWith("make test-zmx-patches")).firstMatch.frame
    let middle = app.cells.containing(startsWith("Pull request #62")).firstMatch.frame
    let last = app.cells.containing(startsWith("New Conversation in fix/zmx-abort")).firstMatch.frame
    let screen = ScreenColors()
    let page = screen.color(at: CGPoint(x: 6, y: first.midY), in: app.frame)
    let row = screen.color(at: CGPoint(x: first.maxX - 12, y: first.midY), in: app.frame)
    let mark = screen.color(at: CGPoint(x: first.minX + 1, y: first.midY), in: app.frame)
    XCTAssertEqual(page.isDark, isDark, "the look isn't the one this run is for: \(page)")
    XCTAssertGreaterThan(mark.distance(to: page), 60, "nothing tells its rows from the page")
    XCTAssertGreaterThan(mark.distance(to: row), 60, "nothing tells its rows from a plain card")
    for (name, place, wanted) in [
      ("top corner", CGPoint(x: first.minX + 2, y: first.minY + 2), page),
      ("top", CGPoint(x: first.midX, y: first.minY + 1), mark),
      ("left of the first row's end", CGPoint(x: first.minX + 1, y: first.maxY - 3), mark),
      ("left of the middle row", CGPoint(x: middle.minX + 1, y: middle.minY + 1), mark),
      ("right of the middle row", CGPoint(x: middle.maxX - 1, y: middle.maxY - 1), mark),
      ("between the first and the middle row", CGPoint(x: middle.minX + 30, y: middle.minY + 1), row),
      ("between the middle and the last row", CGPoint(x: middle.minX + 30, y: middle.maxY - 1), row),
      ("bottom", CGPoint(x: last.midX, y: last.maxY - 1), mark),
      ("bottom corner", CGPoint(x: last.minX + 2, y: last.maxY - 2), page),
    ] {
      let color = screen.color(at: place, in: app.frame)
      XCTAssertLessThan(color.distance(to: wanted), 12, "\(name): \(color), not one rounded block")
    }
  }

  func testTheMarkLeavesTheWordsOfItsRowsAsReadableAsOnAPlainCard() {
    openTheMarkedWorktree()
    let screen = ScreenColors().color(at: CGPoint(x: 6, y: app.frame.height * 0.6), in: app.frame)
    XCTAssertEqual(screen.isDark, isDark, "the look isn't the one this run is for: \(screen)")
    let marked = [
      "pull request": contrast(ofWordsIn: "Pull request #62"),
      "button": contrast(ofWordsIn: "New Conversation in fix/zmx-abort"),
    ]
    let plain = [
      "button": contrast(ofWordsIn: "New Conversation in chore/ci-main-thread-stalls"),
      "pull request": contrast(ofWordsIn: "Pull request #47"),
    ]
    for (name, onMark) in marked {
      let onCard = plain[name] ?? 0
      print("CONTRAST \(isDark ? "dark" : "light") \(name): marked \(onMark), plain \(onCard)")
      XCTAssertGreaterThan(onMark, onCard * 0.9, "\(name): \(onMark) marked, \(onCard) plain")
    }
  }

  private var isDark: Bool { ProcessInfo.processInfo.environment["KAGE_UI_LOOK"] == "dark" }

  private func openTheMarkedWorktree() {
    let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'unread' AND label CONTAINS '7'"))
      .firstMatch
    tap(entry)
    let note = app.staticTexts["Merged, and the branch can go."].firstMatch
    XCTAssertTrue(reach(note), "the notification isn't listed")
    note.tap()
    XCTAssertTrue(app.navigationBars["kage"].waitForExistence(timeout: 10), "the project's page didn't open")
    let worktree = app.staticTexts["fix/zmx-abort"].firstMatch
    XCTAssertTrue(waitUntil(10) { worktree.exists && worktree.isHittable }, "its worktree isn't in sight")
  }

  private func contrast(ofWordsIn start: String) -> Double {
    let button = app.buttons.matching(startsWith(start)).firstMatch
    XCTAssertTrue(reach(button), "\(start) can't be reached")
    sleep(1)
    return ScreenColors().contrast(ofWordsIn: button.frame, in: app.frame)
  }

  func testAPageKeepsTheBackgroundOfTheListItOpenedFrom() {
    let edge = CGPoint(x: 6, y: app.frame.height * 0.6)
    let list = ScreenColors().color(at: edge, in: app.frame)
    open("All ")
    XCTAssertLessThan(
      ScreenColors().color(at: edge, in: app.frame).distance(to: list), 4, "All Projects has a background of its own")
    open("ghostty")
    XCTAssertLessThan(
      ScreenColors().color(at: edge, in: app.frame).distance(to: list), 4, "a project has a background of its own")
  }

  func testAPageClosesWhenItsProjectGoes() throws {
    openKage()
    try change("studio") { projects in projects.removeAll { $0["name"] as? String == "kage" } }
    XCTAssertTrue(app.navigationBars["Sessions"].waitForExistence(timeout: 60), "the page of a gone project stays")
    XCTAssertFalse(app.navigationBars["kage"].exists)
  }

  func testTheOpenSessionStaysOpenWhenItsAgentEndsAndItsRowGoes() throws {
    XCTAssertTrue(app.staticTexts["Needs You"].exists)
    open(working)
    XCTAssertTrue(isOpen(working))
    try change("studio") { projects in
      projects = projects.map { self.withAgents([], self.working, in: $0) }
    }
    sleep(20)
    XCTAssertTrue(isOpen(working), "it closed when its agent ended")
    back()
    let list = app.collectionViews.firstMatch
    XCTAssertTrue(list.staticTexts["Take pictures of the list"].waitForExistence(timeout: 10))
    XCTAssertFalse(list.staticTexts[working].exists, "its row stays")
  }

  func testFoldingItsMacLeavesTheOpenSessionOpen() {
    open(working)
    XCTAssertTrue(isOpen(working))
    back()
    open("Mac Studio")
    XCTAssertTrue(
      app.staticTexts["Take pictures of the list"].firstMatch.waitForNonExistence(timeout: 5), "it didn't fold")
    XCTAssertTrue(app.staticTexts[waiting].firstMatch.exists, "the fold hid a session that needs somebody")
    if isPad { XCTAssertTrue(isOpen(working), "folding its Mac closed it") }
    open("Mac Studio")
    XCTAssertTrue(
      app.staticTexts["Take pictures of the list"].firstMatch.waitForExistence(timeout: 5), "it didn't open")
  }

  func testPagesOpenAndCloseBesideTheOpenSession() {
    openKage()
    open(working)
    XCTAssertTrue(isOpen(working))
    back()
    XCTAssertTrue(app.navigationBars["kage"].waitForExistence(timeout: 5), "the way back isn't the page")
    if isPad {
      XCTAssertTrue(isOpen(working), "it closed beside the page")
      app.navigationBars.buttons["Sessions"].firstMatch.tap()
      XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 5))
      XCTAssertTrue(isOpen(working), "it closed on the way back")
      open("All ")
      open("ghostty")
      XCTAssertTrue(isOpen(working), "it closed beside the second page")
    }
  }

  func testAFoldAndAnOpenPageOutlastTheLock() {
    open("Mac Studio")
    XCTAssertTrue(app.staticTexts[working].firstMatch.waitForNonExistence(timeout: 5), "it didn't fold")
    open("storefront-web")
    XCTAssertTrue(app.navigationBars["storefront-web"].waitForExistence(timeout: 5))
    XCUIDevice.shared.press(.home)
    sleep(3)
    app.activate()
    XCTAssertTrue(app.navigationBars["storefront-web"].waitForExistence(timeout: 30), "the page is gone")
    tap(app.navigationBars.buttons["Sessions"].firstMatch)
    XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts[working].firstMatch.exists, "the fold is gone")
  }
}
