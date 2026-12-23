import XCTest

/// Looks at made-up commands of Claude and decides them with real taps, paired with the Mac that allow-shots.sh in the
/// contract folder sets up. That script answers Face ID and lists the commands in its fake Kage. Nothing runs.
@MainActor
final class ChatAllowUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts["short command"].firstMatch.waitForExistence(timeout: 90), "no projects came")
  }

  func testDecidingClaudesCommandsFromTheCard() throws {
    open("long command")
    XCTAssertTrue(text("Claude asks to run this command").waitForExistence(timeout: 30), "no card")
    sleep(2)
    XCTAssertFalse(app.buttons["Allow Once"].isEnabled, "it can be allowed before its end was in sight")
    picture("1-long-command")
    scrollToTheEnd()
    XCTAssertTrue(waitUntil(5) { app.buttons["Allow Once"].isEnabled }, "it can't be allowed at its end")
    picture("2-long-command-end")

    open("misleading description")
    XCTAssertTrue(text("rm -rf").waitForExistence(timeout: 30), "no card")
    sleep(2)
    picture("3-misleading-description")
    scrollToTheEnd()
    sleep(1)
    picture("3-misleading-description-end")

    open("hidden characters")
    XCTAssertTrue(text("⟨U+202E⟩").waitForExistence(timeout: 30), "a direction character isn't drawn as its code")
    sleep(2)
    picture("4-hidden-characters")
    scrollToTheEnd()
    sleep(1)
    picture("4-hidden-characters-end")

    open("refused command")
    XCTAssertTrue(text("make test").waitForExistence(timeout: 30), "no card")
    scrollToTheEnd()
    tap(words)
    words.typeText("Use make check instead.")
    scrollToTheEnd()
    XCTAssertFalse(app.buttons["Allow Once"].isEnabled, "it can be allowed beside words against it")
    sleep(1)
    picture("5-words-for-a-refusal")
    tap(app.buttons["Don't Allow"])
    XCTAssertTrue(text("Sent to Claude").waitForExistence(timeout: 60), "the Mac's word never came")

    open("short command")
    XCTAssertTrue(text("ls -l").waitForExistence(timeout: 30), "no card")
    sleep(2)
    picture("6-short-command")
    scrollToTheEnd()
    sleep(1)
    picture("6-short-command-end")
    tap(app.buttons["Allow Once"])
    XCTAssertTrue(text("Sent to Claude").waitForExistence(timeout: 60), "the Mac's word never came")
    sleep(2)
    scrollToTheEnd(showing: "Done")
    picture("7-allowed")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("allow-failed") }
  }

  private var words: XCUIElement {
    let hint = "Tell Claude why not (optional)"
    let named = NSPredicate(format: "label == %@ OR placeholderValue == %@", hint, hint)
    return app.descendants(matching: .any).matching(named).firstMatch
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private var card: XCUIElement { app.scrollViews.element(boundBy: max(app.scrollViews.count - 1, 0)) }

  private func scrollToTheEnd(showing label: String = "Allow Once") {
    let button = app.buttons[label]
    let isWhole = { button.exists && button.isHittable && button.frame.maxY <= self.card.frame.maxY }
    for _ in 0..<120 where !isWhole() {
      let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
      let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
      low.press(forDuration: 0.02, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0)
    }
    XCTAssertTrue(isWhole(), "\(button.frame) is cut by the card's edge, \(card.frame)")
  }

  private func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      tap(app.navigationBars.buttons.element(boundBy: 0))
    }
    let row = app.staticTexts[title].firstMatch
    for _ in 0..<6 where !(row.waitForExistence(timeout: 10) && row.isHittable) { app.swipeUp() }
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
