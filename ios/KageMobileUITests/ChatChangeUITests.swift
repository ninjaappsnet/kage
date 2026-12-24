import XCTest

/// Looks at made-up file changes of Claude and decides them with real taps, paired with the Mac that change-shots.sh in
/// the contract folder sets up. That script answers Face ID and lists the changes in its fake Kage. No file is changed.
@MainActor
final class ChatChangeUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private var projects: XCUIElement {
    app.buttons.matching(NSPredicate(format: "label MATCHES %@", "All Projects, [1-9].*")).firstMatch
  }

  override func setUp() async throws {
    continueAfterFailure = false
    for _ in 0..<3 {
      app.launch()
      if projects.waitForExistence(timeout: 45) { return }
    }
    picture("no-projects")
    XCTFail("no projects came")
  }

  func testDecidingClaudesFileChangesFromTheCard() throws {
    looks(at: "one line edit", "1-one-line")
    looks(at: "only the indentation", "2-indentation")
    looks(at: "forty places", "3-forty-places")
    looks(at: "a new file", "4-new-file")
    looks(at: "four hundred lines", "5-four-hundred-lines", inTheMiddle: true)
    looks(at: "most lines lost", "6-most-lines-lost")
    looks(at: "hidden characters in a change", "7-hidden-characters")
    looks(at: "real marks", "8-real-marks")

    looks(at: "the file changed", "9-file-changed")
    tap(app.buttons["Allow Once"])
    isPutAway(
      saying: "Allow Once wasn't passed on: the file changed. Answer in the terminal.", "9-file-changed-foot")

    looks(at: "a lost reply", "10-lost-reply")
    tap(app.buttons["Allow Once"])
    isPutAway(
      saying: "It isn't known whether the answer arrived. Check the terminal.",
      "10-lost-reply-foot")
  }

  func testEveryRowOfAChangeIsSeenOnTheWayDown() throws {
    walks(down: "only the indentation", "2-indentation")
    walks(down: "hidden characters in a change", "7-hidden-characters")
    walks(down: "real marks", "8-real-marks")
  }

  private func walks(down title: String, _ name: String) {
    open(title)
    XCTAssertTrue(text("Claude asks to ").waitForExistence(timeout: 30), "no card")
    sleep(2)
    var step = 1
    picture("\(name)-walk-01")
    while !isAtTheEnd, step < 60 {
      drag()
      sleep(1)
      step += 1
      picture(name + String(format: "-walk-%02d", step))
    }
    XCTAssertTrue(isAtTheEnd, "the end wasn't reached in \(step) steps")
  }

  private func looks(at title: String, _ name: String, inTheMiddle: Bool = false) {
    open(title)
    XCTAssertTrue(text("Claude asks to ").waitForExistence(timeout: 30), "no card")
    sleep(2)
    picture(name)
    if inTheMiddle {
      for _ in 0..<2 { flick() }
      sleep(1)
      picture(name + "-middle")
    }
    scrollToTheEnd()
    XCTAssertTrue(waitUntil(5) { app.buttons["Allow Once"].isEnabled }, "it can't be allowed at its end")
    picture(name + "-end")
  }

  private func isPutAway(saying words: String, _ name: String) {
    let done = app.buttons["Done"]
    XCTAssertTrue(waitUntil(60) { done.exists && done.isHittable }, "Done isn't in sight")
    XCTAssertTrue(text(words).isHittable, "the outcome isn't in sight")
    sleep(1)
    picture(name)
    done.tap()
    XCTAssertTrue(waitUntil(10) { !done.exists }, "the card stays")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("change-failed") }
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private var card: XCUIElement { app.scrollViews.element(boundBy: max(app.scrollViews.count - 1, 0)) }

  private var isAtTheEnd: Bool {
    let button = app.buttons["Allow Once"]
    return button.exists && button.isHittable && button.frame.maxY <= card.frame.maxY
  }

  private func scrollToTheEnd() {
    for _ in 0..<30 where !isAtTheEnd {
      for _ in 0..<5 { flick() }
      sleep(1)
    }
    XCTAssertTrue(isAtTheEnd, "\(app.buttons["Allow Once"].frame) is cut by the card's edge, \(card.frame)")
  }

  private func drag() {
    let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
    let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.46))
    low.press(forDuration: 0.02, thenDragTo: high, withVelocity: 300, thenHoldForDuration: 0.5)
  }

  /// By places on the screen, because looking an element up among hundreds of lines takes seconds.
  private func flick() {
    let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
    let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
    low.press(forDuration: 0.02, thenDragTo: high, withVelocity: 6000, thenHoldForDuration: 0)
  }

  private func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      tap(app.navigationBars.buttons.element(boundBy: 0))
    }
    let row = app.staticTexts[title].firstMatch
    let clear = app.frame.insetBy(dx: 0, dy: 130)
    for turn in 0..<40 {
      if row.waitForExistence(timeout: turn == 0 ? 10 : 1), clear.contains(row.frame) { break }
      if turn < 20 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
    }
    tap(row)
  }

  private func tap(_ element: XCUIElement) {
    let isThere = waitUntil(60) { element.exists && element.isHittable && element.isEnabled }
    XCTAssertTrue(isThere, "\(element) never became tappable")
    element.tap()
  }

  private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if condition() { return true }
      sleep(1)
    }
    return condition()
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let look = environment["KAGE_UI_LOOK"] ?? "light"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
