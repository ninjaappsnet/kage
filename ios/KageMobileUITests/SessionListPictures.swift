import XCTest

/// Pictures of the first screen and its pages over made-up Macs. Only pictures.sh in the contract folder runs it.
@MainActor
final class SessionListPictures: SessionListTestCase {
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    try XCTSkipIf(environment["KAGE_UI_PICTURES"] == nil, "only pictures.sh runs this")
    try await super.setUp()
  }

  func testStart() {
    picture("1-start")
    let last = app.buttons["Add Mac"].firstMatch
    for screen in 1..<60 where !(last.exists && last.isHittable) {
      swipe()
      if screen <= 3 { picture("1-start-scrolled-\(screen)") }
    }
    picture("1-start-end")
  }

  func testMarks() {
    for title in ["Import stopped at row 40,112", working] {
      XCTAssertTrue(reach(app.staticTexts[title].firstMatch), "\(title) isn't listed")
      picture("1-mark-\(title.prefix(6))")
    }
  }

  func testHeadings() throws {
    try change("studio") { projects in
      projects = projects.map { $0["name"] as? String == "scratch" ? self.withAgent("python3", in: $0) : $0 }
    }
    let asked = questions(to: "studio")
    XCTAssertTrue(waitUntil(60) { questions(to: "studio") > asked + 1 }, "the app never asked again")
    for (project, name) in [("scratch", "folder"), ("conference-talk-2027", "one-worktree")] {
      XCTAssertTrue(reach(app.buttons.matching(startsWith(project)).firstMatch), "\(project) isn't listed")
      picture("1-heading-\(name)")
    }
  }

  func testPages() {
    openKage()
    picture("2-all-worktrees")
    swipe()
    picture("2-all-worktrees-scrolled")
    app.navigationBars.buttons["Sessions"].firstMatch.tap()
    sleep(1)
    open("All ")
    picture("2-all-projects")
    open("ghostty")
    picture("2-project-without-session")
  }

  func testWorkspace() {
    app.buttons["Workspace"].firstMatch.tap()
    sleep(1)
    picture("3-workspaces")
    app.buttons["Client Work"].firstMatch.tap()
    sleep(1)
    picture("3-one-workspace")
  }

  func testFolded() {
    let mac = app.buttons.matching(startsWith("Mac Studio")).firstMatch
    XCTAssertTrue(reach(mac), "the Mac isn't in sight")
    mac.tap()
    sleep(1)
    XCTAssertEqual(mac.value as? String, "Folded")
    XCTAssertTrue(reach(mac), "the folded Mac isn't in sight")
    picture("4-folded")
  }

  func testAlerts() throws {
    try "Kage couldn't open a tab in this folder.".write(to: failNewTab, atomically: true, encoding: .utf8)
    openKage()
    XCTAssertTrue(reach(app.staticTexts["zsh"].firstMatch))
    app.staticTexts["zsh"].firstMatch.press(forDuration: 1.2)
    tapClose()
    XCTAssertTrue(app.alerts["Close zsh?"].waitForExistence(timeout: 10))
    picture("5-question-on-page")
    app.alerts.buttons["Cancel"].firstMatch.tap()
    let menu = app.buttons["New Tab in main"].firstMatch
    XCTAssertTrue(reach(menu))
    tap(menu)
    tap(app.buttons["Shell"].firstMatch)
    XCTAssertTrue(app.alerts["Couldn't Open a New Tab"].waitForExistence(timeout: 60))
    picture("5-failure-on-page")
  }

  func testNotificationWithoutATab() {
    let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'unread'")).firstMatch
    tap(entry)
    let note = app.staticTexts["Merged, and the branch can go."].firstMatch
    XCTAssertTrue(reach(note), "the notification isn't listed")
    note.tap()
    XCTAssertTrue(app.navigationBars["kage"].waitForExistence(timeout: 10))
    picture("5-notification-without-a-tab")
  }

  func testBesideASession() throws {
    try XCTSkipUnless(isPad, "only the iPad shows both")
    tap(app.staticTexts[waiting].firstMatch)
    XCTAssertTrue(isOpen(waiting))
    picture("6-beside-session")
    let row = app.collectionViews.firstMatch.staticTexts[working].firstMatch
    XCTAssertTrue(reach(row), "the row isn't in sight")
    row.tap()
    XCTAssertTrue(isOpen(working))
    picture("6-beside-session-working")
    openKage()
    picture("6-beside-page")
  }

  func testOneMacWithOneSession() { picture("7-one-session") }

  func testNothingRunning() { picture("8-nothing-running") }

  func testMacsAway() throws {
    try tell("book", "refuse")
    try tell("mini", "lose")
    raise("iMac in the Hall")
    picture("9-mac-older")
    raise("MacBook Pro 16 of the Design Room")
    XCTAssertTrue(app.buttons["Try Again"].firstMatch.waitForExistence(timeout: 120), "nothing says it is refused")
    XCTAssertFalse(app.staticTexts["Runner disk is full again"].exists, "its rows stay")
    picture("9-mac-refusing")
    raise("Mac mini in the Office")
    picture("9-mac-away")
    try tell("book", "back")
    try tell("mini", "back")
  }

  private func withAgent(_ title: String, in project: [String: Any]) -> [String: Any] {
    withAgents([["kind": "claude", "activity": "idle"]], title, in: project)
  }

  /// Scrolls until the Mac's heading stands in the upper part of the screen, or the list ends.
  private func raise(_ mac: String) {
    let heading = app.descendants(matching: .any).matching(startsWith(mac)).firstMatch
    XCTAssertTrue(reach(heading), "\(mac) isn't listed")
    let side = isPad ? 0.15 : 0.5
    for _ in 0..<4 where heading.exists && heading.frame.minY > app.frame.height * 0.4 {
      app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.6))
        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.45)))
    }
  }

  private func swipe() {
    let side = isPad ? 0.15 : 0.5
    app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.75))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.2)))
    sleep(1)
  }

  private func picture(_ name: String) {
    sleep(1)
    guard let folder = environment["KAGE_UI_SHOTS"], let look = environment["KAGE_UI_LOOK"] else { return }
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(isPad ? "iPad" : "iPhone")-\(look)-\(name).png")
    do {
      try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    } catch {
      XCTFail("\(url.path): \(error)")
    }
  }
}
