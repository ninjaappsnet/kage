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
