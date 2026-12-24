import XCTest

/// Looks at made-up commands of Claude and decides them with real taps, paired with the Mac that allow-shots.sh in the
/// contract folder sets up. That script answers Face ID and lists the commands in its fake Kage. Nothing runs.
@MainActor
final class ChatAllowUITests: XCTestCase {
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

  func testDecidingClaudesCommandsFromTheCard() throws {
    open("long command")
    XCTAssertTrue(text("Claude asks to run this command").waitForExistence(timeout: 30), "no card")
    sleep(2)
    XCTAssertFalse(app.buttons["Allow Once"].isEnabled, "it can be allowed before its end was in sight")
    picture("1-long-command")
    scrollToTheEnd()
    XCTAssertTrue(waitUntil(5) { app.buttons["Allow Once"].isEnabled }, "it can't be allowed at its end")
    picture("2-long-command-end")
    ask("close-long-command")
    putsAwayWithoutScrolling("8-closed-long-command")

    open("three questions")
    XCTAssertTrue(text("Which colour should the button have?").waitForExistence(timeout: 30), "no card")
    sleep(2)
    ask("close-three-questions")
    putsAwayWithoutScrolling("9-closed-question")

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
    sleep(1)
    picture("5-words-while-typing")
    scrollToTheEnd()
    XCTAssertFalse(app.buttons["Allow Once"].isEnabled, "it can be allowed beside words against it")
    sleep(1)
    picture("5-words-for-a-refusal")
    tap(app.buttons["Don't Allow"])
    XCTAssertTrue(
      waitUntil(60) { self.text("Don't Allow sent to Claude.").isHittable }, "the refusal's outcome isn't in sight")

    open("short command")
    XCTAssertTrue(text("ls -l").waitForExistence(timeout: 30), "no card")
    sleep(2)
    picture("6-short-command")
    scrollToTheEnd()
    sleep(1)
    picture("6-short-command-end")
    tap(app.buttons["Allow Once"])
    XCTAssertTrue(waitUntil(60) { self.text("Allow Once sent to Claude.").isHittable }, "the outcome isn't in sight")
    XCTAssertTrue(waitUntil(30) { self.app.buttons["Done"].isHittable }, "Done isn't in sight")
    picture("7-allowed")

    open("lost answer")
    XCTAssertTrue(text("make install").waitForExistence(timeout: 30), "no card")
    scrollToTheEnd()
    tap(app.buttons["Allow Once"])
    let unknown = "It isn't known whether the answer arrived. Claude no longer asks this."
    XCTAssertTrue(waitUntil(60) { self.text(unknown).isHittable }, "the outcome isn't in sight")
    XCTAssertTrue(waitUntil(30) { self.app.buttons["Done"].isHittable }, "Done isn't in sight")
    picture("10-not-known")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("allow-failed") }
  }

  private var words: XCUIElement {
    let kinds = [XCUIElement.ElementType.textView, .textField].map(\.rawValue)
    let named = NSPredicate(format: "label == %@ AND elementType IN %@", "Tell Claude why not (optional)", kinds)
    return app.descendants(matching: .any).matching(named).firstMatch
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private var card: XCUIElement { app.scrollViews.element(boundBy: max(app.scrollViews.count - 1, 0)) }

  private func scrollToTheEnd() {
    let button = app.buttons["Allow Once"]
    let isWhole = { button.exists && button.isHittable && button.frame.maxY <= self.card.frame.maxY }
    for _ in 0..<120 where !isWhole() {
      let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
      let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
      low.press(forDuration: 0.02, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0)
    }
    XCTAssertTrue(isWhole(), "\(button.frame) is cut by the card's edge, \(card.frame)")
  }

  private func putsAwayWithoutScrolling(_ name: String) {
    let done = app.buttons["Done"]
    XCTAssertTrue(waitUntil(30) { done.exists && done.isHittable }, "Done isn't in sight")
    XCTAssertTrue(text("Claude no longer asks this.").isHittable, "the closing line isn't in sight")
    sleep(1)
    picture(name)
    done.tap()
    XCTAssertTrue(waitUntil(10) { !done.exists }, "the card stays")
  }

  /// Returns once the script has done it.
  private func ask(_ name: String) {
    let bench = URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent")
    let file = bench.appendingPathComponent(name)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "nobody does \(name)")
  }

  private func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      tap(app.navigationBars.buttons.element(boundBy: 0))
    }
    let row = app.staticTexts[title].firstMatch
    for turn in 0..<16 where !(row.waitForExistence(timeout: turn == 0 ? 10 : 2) && row.isHittable) {
      if turn < 8 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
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
