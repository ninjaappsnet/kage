import XCTest

/// Taps the real app, paired with the Mac the script in the contract folder sets up (ui-tests.sh).
@MainActor
final class TabsUITests: XCTestCase {
  let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private var requestsBefore = 0

  override func setUp() async throws {
    continueAfterFailure = false
    requestsBefore = allRequests().count
    app.launch()
    openPage()
    XCTAssertTrue(
      app.staticTexts["review the tests"].firstMatch.waitForExistence(timeout: 20), "its page shows no tabs")
  }

  func testSwipingATabAndTappingCloseTabAsksFirstAndCancelKeepsTheTab() {
    let title = "review the tests"
    pictureOfSwipe(title, "swipe-actions")
    closeButton.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "no question after tapping Close Tab")
    picture("swipe-close-asks")
    XCTAssertEqual(queries(action: "close"), [], "closed before the answer")
    app.alerts.buttons["Cancel"].tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
    waitForTheNextSnapshot()
    XCTAssertTrue(row(title).exists, "the tab left the list after Cancel")
    XCTAssertTrue(macHasTab(title))
    XCTAssertEqual(queries(action: "close"), [])
  }

  func testLongPressingATabAndTappingCloseTabAsksFirstAndCancelKeepsTheTab() {
    let title = "make the greeting friendlier"
    longPress(title)
    XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
    picture("long-press-menu")
    closeButton.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "no question after tapping Close Tab")
    XCTAssertEqual(queries(action: "close"), [], "closed before the answer")
    app.alerts.buttons["Cancel"].tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
    waitForTheNextSnapshot()
    XCTAssertTrue(row(title).exists, "the tab left the list after Cancel")
    XCTAssertTrue(macHasTab(title))
    XCTAssertEqual(queries(action: "close"), [])
  }

  func testConfirmingTheCloseOfARowClosesThatTabAndNoOther() {
    let title = "session number 2"
    longPress(title)
    closeButton.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
    app.alerts.buttons["Close Tab"].tap()
    XCTAssertTrue(waitUntil(timeout: 60) { !self.macHasTab(title) }, "the Mac still has the tab")
    waitForTheNextSnapshot()
    XCTAssertFalse(row(title).exists, "still listed")
    XCTAssertEqual(queries(action: "close").count, 1)
    XCTAssertTrue(row("session number 4").exists, "another tab left the list")
    XCTAssertTrue(app.alerts.allElementsBoundByIndex.isEmpty, "\(alertTexts())")
  }

  func testClosingTheTabOnScreenClosesItAndLeavesTheSessionWithoutAnErrorAlert() {
    let title = "session number 3"
    tap(row(title))
    XCTAssertTrue(exists(app.buttons["Tab Options"], within: 20, missing: "session-without-menu"))
    app.buttons["Tab Options"].tap()
    picture("tab-options-menu")
    app.buttons["Close Tab"].tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
    picture("session-close-asks")
    app.alerts.buttons["Close Tab"].tap()
    XCTAssertTrue(waitUntil(timeout: 60) { !self.macHasTab(title) }, "the Mac still has the tab")
    sleep(3)
    XCTAssertEqual(alertTexts(), [], "an alert after the tab closed")
  }

  func testATabThatLeftTheMacWhileAskedIsReportedAndLaterAlertsStillShow() {
    longPress("session number 1")
    closeButton.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
    removeFromMac("session number 1")
    waitForTheNextSnapshot()
    app.alerts.buttons["Close Tab"].tap()
    XCTAssertTrue(
      waitUntil(timeout: 20) { self.alertTexts().contains { $0.contains("Couldn't Close Tab") } },
      "the failure never showed: \(alertTexts())")
    picture("tab-gone-reported")
    app.alerts.buttons["OK"].tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
    longPress("session number 4")
    closeButton.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "no alert can be shown any more")
    app.alerts.buttons["Cancel"].tap()
  }

  func testTheNewTabMenuOfTheSecondWorktreeOpensTheTabInThatWorktree() {
    let menu = app.buttons["New Tab in feature"]
    XCTAssertTrue(menu.waitForExistence(timeout: 10))
    menu.tap()
    picture("new-tab-menu")
    app.buttons["Shell"].tap()
    XCTAssertTrue(waitUntil(timeout: 60) { !self.deeplinks().isEmpty }, "no new tab was asked for")
    let sent = deeplinks()
    XCTAssertEqual(sent.count, 1)
    XCTAssertTrue(
      sent[0].removingPercentEncoding?.contains("app-feature") == true, "asked for another worktree: \(sent[0])")
    waitForTheNextSnapshot()
    let worktree = app.staticTexts["feature"].firstMatch
    let opened = app.cells.containing(.staticText, identifier: "zsh").firstMatch
    XCTAssertTrue(waitUntil(timeout: 30) { opened.exists }, "the new tab never listed")
    XCTAssertGreaterThan(opened.frame.minY, worktree.frame.minY, "the new tab is above its worktree")
    XCTAssertTrue(app.staticTexts["main"].firstMatch.frame.minY < worktree.frame.minY)
  }

  func testTheNewTabButtonIsWholeAtTheLargestTextSizeInTheNarrowSidebar() {
    app.terminate()
    app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    app.launch()
    openPage()
    let menu = app.buttons["New Tab in main"]
    XCTAssertTrue(exists(menu, within: 20, missing: "new-tab-largest-type-missing"))
    sleep(2)
    picture("new-tab-largest-type")
    XCTAssertLessThanOrEqual(menu.frame.maxX, app.collectionViews.firstMatch.frame.maxX, "it leaves the sidebar")
    XCTAssertGreaterThanOrEqual(menu.frame.width, 44)
    XCTAssertGreaterThanOrEqual(menu.frame.height, 44)
  }

  func testStartingATabAsksTheMacOnce() {
    tap(row("write the release notes"))
    let start = app.buttons["Start Tab"]
    XCTAssertTrue(exists(start, within: 20, missing: "start-not-offered"))
    picture("start-offered")
    tap(start)
    XCTAssertTrue(waitUntil(timeout: 90) { !self.queries(action: "start").isEmpty }, "nothing was sent")
    XCTAssertTrue(waitUntil(timeout: 60) { !start.exists }, "Start Tab is still offered")
    XCTAssertEqual(queries(action: "start").count, 1)
    XCTAssertFalse(app.staticTexts["Couldn't Start This Tab"].exists)
  }

  func testRetryAfterAFailedStartAsksTheMacAgainAndShowsTheReasonAgain() {
    tap(row("fix the flaky build"))
    let start = app.buttons["Start Tab"]
    XCTAssertTrue(start.waitForExistence(timeout: 20))
    tap(start)
    let failed = app.staticTexts["Couldn't Start This Tab"]
    XCTAssertTrue(failed.waitForExistence(timeout: 90), "no failure shown")
    XCTAssertTrue(app.staticTexts["The tab's session didn't start."].exists)
    picture("start-failed")
    XCTAssertEqual(queries(action: "start").count, 1)
    tap(app.buttons["Retry"])
    XCTAssertTrue(waitUntil(timeout: 90) { self.queries(action: "start").count == 2 }, "Retry sent nothing")
    XCTAssertTrue(failed.waitForExistence(timeout: 60), "the second failure never showed")
    XCTAssertEqual(queries(action: "start").count, 2)
  }
}

extension TabsUITests {
  private func openPage() {
    for name in ["All Projects", "app"] {
      let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
      XCTAssertTrue(button.waitForExistence(timeout: 90), "\(name) never came")
      tap(button)
    }
  }

  private var closeButton: XCUIElement { app.buttons["Close Tab"].firstMatch }

  private func row(_ title: String) -> XCUIElement {
    app.cells.containing(.staticText, identifier: title).firstMatch
  }

  private func longPress(_ title: String) {
    for _ in 0..<3 {
      app.staticTexts[title].firstMatch.press(forDuration: 1.2)
      if closeButton.waitForExistence(timeout: 4) { return }
    }
  }

  private func alertTexts() -> [String] {
    app.alerts.allElementsBoundByIndex.map { alert in
      ([alert.label] + alert.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " | ")
    }
  }

  /// The list misses a swipe made in its first second on screen.
  private func pictureOfSwipe(_ title: String, _ name: String) {
    for _ in 0..<2 where !closeButton.exists {
      row(title).swipeLeft(velocity: .slow)
      _ = closeButton.waitForExistence(timeout: 5)
    }
    XCTAssertTrue(closeButton.exists, "swiping showed no Close Tab")
    picture(name)
  }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitUntil(timeout: 20) { element.exists && element.isHittable }, "\(element) never became tappable")
    element.tap()
  }

  private func exists(_ element: XCUIElement, within seconds: TimeInterval, missing name: String) -> Bool {
    if element.waitForExistence(timeout: seconds) { return true }
    picture(name)
    return false
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-ui-\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  private func waitForTheNextSnapshot() { sleep(12) }

  private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
      if condition() { return true }
      sleep(1)
    }
    return condition()
  }

  private var tabsFolder: URL { URL(fileURLWithPath: environment["KAGE_UI_TABS"] ?? "/nonexistent") }

  private func tabFile(_ title: String) -> URL? {
    let files = (try? FileManager.default.contentsOfDirectory(at: tabsFolder, includingPropertiesForKeys: nil)) ?? []
    return files.first { file in
      guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
        let tab = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return false }
      return tab["title"] as? String == title
    }
  }

  private func macHasTab(_ title: String) -> Bool { tabFile(title) != nil }

  private func removeFromMac(_ title: String) {
    if let file = tabFile(title) { try? FileManager.default.removeItem(at: file) }
  }

  private func requests() -> [[String: Any]] { Array(allRequests().dropFirst(requestsBefore)) }

  private func allRequests() -> [[String: Any]] {
    guard let path = environment["KAGE_UI_QUERIES"], let text = try? String(contentsOfFile: path, encoding: .utf8)
    else { return [] }
    return text.split(separator: "\n").compactMap {
      try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
    }
  }

  private func queries(action: String) -> [String] {
    requests().filter { $0["query"] as? String == "host-tab" && $0["action"] as? String == action }
      .map { $0["tabID"] as? String ?? "" }
  }

  private func deeplinks() -> [String] { requests().compactMap { $0["deeplink"] as? String } }
}
