import XCTest

/// Throwaway: pictures of the projects list over the made-up Macs.
@MainActor
final class ListShotsUITests: XCTestCase {
  let app = XCUIApplication()
  let environment = ProcessInfo.processInfo.environment
  var look: String { environment["LIST_LOOK"] ?? "light" }

  override func setUp() async throws {
    continueAfterFailure = true
    app.launchEnvironment["KageSample"] = environment["LIST_SAMPLE"]
    if name.contains("Small") { app.launchEnvironment["KageSampleMacs"] = "small" }
    if name.contains("Quiet") { app.launchEnvironment["KageSampleMacs"] = "quiet" }
    if name.contains("Away") {
      app.launchEnvironment["KageSampleMacs"] = "mini,old,book"
      app.launchEnvironment["KageSampleRefused"] = "book"
    }
    if name.contains("Vanish") { app.launchEnvironment["KageSampleLater"] = "1" }
    for key in ["KageSampleMacs", "KageSampleOffline", "KageSampleNeverAnswered"] {
      if let value = environment["LIST_" + key] { app.launchEnvironment[key] = value }
    }
    if name.contains("After") || name.contains("Walk") { app.launchEnvironment["KageListPrototype"] = "1" }
    if environment["LIST_SHOTS"]?.isEmpty == false, UIDevice.current.userInterfaceIdiom == .pad {
      XCUIDevice.shared.orientation = .landscapeLeft
    }
    if name.contains("Subagents") { app.launchEnvironment["KageListSubagents"] = "1" }
    app.launch()
    sleep(5)
  }

  static let waiting = "Show a plan as a card and send it back with a reason"
  static let working = "Rethink the projects list on the phone"

  func testAfterStart() {
    picture("1-start")
    var screens = 0
    let last = app.buttons["Add Mac"].firstMatch
    while !(last.exists && last.isHittable), screens < 40 {
      swipe()
      screens += 1
      if screens <= 2 { picture("1-start-scrolled-\(screens)") }
    }
    picture("1-start-end")
    print("LIST after: swipes to the end: \(screens)")
  }

  func testAfterSubagents() {
    open("3 subagents working")
    sleep(1)
    picture("B-subagents-made-up")
  }

  func testAfterProjects() {
    open("All 25 projects")
    sleep(1)
    picture("2-all-projects")
    open("ghostty")
    sleep(1)
    picture("2-project-without-session")
  }

  func testAfterWorktrees() {
    open("kage, show all 9 worktrees")
    sleep(1)
    picture("2-all-worktrees")
  }

  func testAfterFiltered() {
    app.buttons["Workspace"].firstMatch.tap()
    sleep(1)
    picture("3-workspaces")
    app.buttons["Client Work"].firstMatch.tap()
    sleep(2)
    picture("3-filtered")
  }

  func testAfterFolded() {
    open("Mac Studio")
    sleep(1)
    picture("4-folded")
  }

  func testAfterAway() {
    sleep(3)
    picture("5-macs-away-older-refused")
  }

  func testAfterSmall() { picture("8-one-small-project") }

  func testAfterQuiet() { picture("9-nothing-runs") }

  func testWalkTaps() {
    app.staticTexts[Self.waiting].firstMatch.tap()
    XCTAssertTrue(app.buttons["Open Terminal"].firstMatch.waitForExistence(timeout: 5), "1 tap: the waiting session")
    print("LIST taps to the waiting session: 1")
    back()
    open("All 25 projects")
    open("ghostty")
    app.buttons["New Conversation in main"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Claude starts here on Mac Studio with your first message."].firstMatch.waitForExistence(timeout: 5), "3 taps: a new conversation in a quiet project")
    print("LIST taps to a new conversation in a quiet project: 3")
  }

  func testWalkNotification() {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unread, '")).firstMatch.tap()
    let note = app.staticTexts["Merged, and the branch can go."].firstMatch
    XCTAssertTrue(note.waitForExistence(timeout: 5), "the notification isn't listed")
    _ = reach(note)
    note.tap()
    XCTAssertTrue(app.navigationBars["kage"].waitForExistence(timeout: 8), "the project's page didn't open")
    sleep(2)
    XCTAssertTrue(app.staticTexts["fix/zmx-abort"].firstMatch.isHittable, "its worktree isn't on screen")
    picture("8-notification-without-tab")
  }

  func testWalkAlerts() {
    open("kage, show all 9 worktrees")
    app.staticTexts["zsh"].firstMatch.press(forDuration: 1.2)
    XCTAssertTrue(app.buttons["Close Tab"].firstMatch.waitForExistence(timeout: 5), "no menu")
    sleep(1)
    app.buttons["Close Tab"].firstMatch.tap()
    XCTAssertTrue(app.alerts["Close zsh?"].waitForExistence(timeout: 10), "no question on the page after the long press")
    sleep(1)
    picture("8-question-on-page")
    app.alerts.buttons["Cancel"].firstMatch.tap()
    sleep(2)
    app.cells.containing(.staticText, identifier: "zsh").firstMatch.swipeLeft(velocity: .slow)
    XCTAssertTrue(app.buttons["Close Tab"].firstMatch.waitForExistence(timeout: 5), "no swipe action")
    sleep(1)
    app.buttons["Close Tab"].firstMatch.tap()
    XCTAssertTrue(app.alerts["Close zsh?"].waitForExistence(timeout: 10), "no question on the page after the swipe")
    app.alerts.buttons["Cancel"].firstMatch.tap()
    sleep(2)
    app.buttons["New Tab in main"].firstMatch.tap()
    app.buttons["Shell"].firstMatch.tap()
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 20), "no failure on the page")
    sleep(1)
    picture("8-failure-on-page")
    app.alerts.buttons["OK"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["kage"].exists, "the page closed")
  }

  func testWalkLock() {
    open("Mac Studio")
    open("storefront-web")
    XCTAssertTrue(app.navigationBars["storefront-web"].waitForExistence(timeout: 5), "no page")
    XCUIDevice.shared.press(.home)
    sleep(3)
    app.activate()
    sleep(5)
    picture("7-back-after-lock")
    XCTAssertTrue(app.navigationBars["storefront-web"].exists, "the page is gone after the lock")
    if app.navigationBars["storefront-web"].exists { app.navigationBars.buttons.firstMatch.tap(); sleep(2) }
    XCTAssertFalse(app.staticTexts["Take pictures of the list"].exists, "the fold is gone after the lock")
  }

  func testWalkBeside() {
    app.staticTexts[Self.waiting].firstMatch.tap()
    sleep(3)
    picture("6-beside-session")
    open("kage, show all 9 worktrees")
    sleep(1)
    picture("6-beside-worktrees")
    XCTAssertTrue(app.buttons["Open Terminal"].exists, "the session closed when the page opened")
    app.navigationBars.buttons["Sessions"].firstMatch.tap()
    sleep(1)
    XCTAssertTrue(app.buttons["Open Terminal"].exists, "the session closed on the way back")
  }

  func testWalkFoldBeside() {
    app.staticTexts[Self.working].firstMatch.tap()
    sleep(3)
    open("Mac Studio")
    sleep(3)
    picture("6-beside-folded")
    XCTAssertFalse(app.staticTexts["No Session Open"].exists, "folding its Mac closed the session")
  }

  func testWalkVanish() {
    app.staticTexts[Self.working].firstMatch.tap()
    sleep(25)
    picture("6-vanished-from-list")
    XCTAssertFalse(app.staticTexts["No Session Open"].exists, "the session closed when its agent ended")
    XCTAssertFalse(app.buttons["Add Mac"].exists && UIDevice.current.userInterfaceIdiom == .phone, "the app went back to the list")
    XCTAssertTrue(app.staticTexts[Self.working].exists, "the session's title is gone")
    back()
    let rows = app.collectionViews.firstMatch.staticTexts
    XCTAssertTrue(rows["Take pictures of the list"].waitForExistence(timeout: 5), "the list isn't on screen")
    XCTAssertFalse(rows[Self.working].exists, "the row never went away, so this test showed nothing")
  }

  private func swipe() {
    let x = UIDevice.current.userInterfaceIdiom == .pad ? 0.15 : 0.5
    app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.75))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.2)))
    sleep(1)
  }

  private func back() {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return }
    app.navigationBars.buttons.firstMatch.tap()
    sleep(2)
  }

  private func button(_ start: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
  }

  private func reach(_ element: XCUIElement) -> Bool {
    let screen = app.frame.height
    let top: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 76 : 120
    let isClear = { element.exists && element.isHittable && element.frame.minY > top && element.frame.maxY < screen - 60 }
    for _ in 0..<60 where !isClear() {
      let isAbove = element.exists && !element.frame.isEmpty && element.frame.minY <= top
      let x = UIDevice.current.userInterfaceIdiom == .pad ? 0.15 : 0.5
      let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: isAbove ? 0.45 : 0.6))
      from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: isAbove ? 0.6 : 0.4)))
    }
    return isClear()
  }

  private func open(_ start: String) {
    let element = button(start)
    guard reach(element) else { return XCTFail("\(start) not reachable") }
    element.tap()
    sleep(1)
  }

  func testBefore() {
    picture("1-start")
    var screens = 1
    let last = app.staticTexts["archive/2019"].firstMatch
    while !(last.exists && last.isHittable), screens < 60 {
      app.swipeUp()
      screens += 1
      if screens <= 4 { picture("\(screens)-scrolled") }
    }
    sleep(1)
    picture("9-end")
    print("LIST swipes to the end: \(screens - 1)")
  }

  func picture(_ name: String) {
    guard let folder = environment["LIST_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(look)-\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
