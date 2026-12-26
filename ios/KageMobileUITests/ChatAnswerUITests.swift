import XCTest

/// Answers made-up requests of Kage's hook with real taps, paired with the Mac that answer-shots.sh in the contract
/// folder sets up. That script answers Face ID and lists the requests in its fake Kage.
@MainActor
final class ChatAnswerUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts["one question"].firstMatch.waitForExistence(timeout: 90), "no projects came")
  }

  func testAnsweringClaudesQuestionsFromTheCard() throws {
    open("one question")
    XCTAssertTrue(text("Which colour should the button be?").waitForExistence(timeout: 30), "no card")
    sleep(1)
    picture("1-one-question")
    tap(option("Blue"))
    XCTAssertTrue(text("Claude will be told").waitForExistence(timeout: 10))
    picture("2-one-question-picked")
    scroll(toTheWhole: "Send to Claude")
    tap(app.buttons["Send to Claude"])
    XCTAssertTrue(text("Sent to Claude").waitForExistence(timeout: 60), "the Mac's word never came")
    sleep(2)
    let done = app.buttons["Done"]
    let box = app.textViews["Message"].firstMatch
    XCTAssertTrue(waitUntil(30) { done.isHittable && box.exists }, "Done isn't in sight")
    XCTAssertLessThanOrEqual(done.frame.maxY, box.frame.minY, "Done is cut by the message box")
    sleep(1)
    picture("3-sent")

    open("several questions")
    XCTAssertTrue(text("Which tests should run before the release?").waitForExistence(timeout: 30), "no card")
    sleep(1)
    picture("4-several-questions")
    for label in ["Green", "Unit tests", "Snapshot tests", "Delete it"] {
      scroll(until: { option(label).isHittable })
      tap(option(label))
    }
    scroll(toTheWhole: "Send to Claude")
    sleep(1)
    picture("5-several-questions-picked")

    open("own words")
    XCTAssertTrue(text("What should the greeting say in the evening?").waitForExistence(timeout: 30), "no card")
    let field = ownWords
    tap(field)
    field.typeText("Good evening, with the person's first name")
    XCTAssertTrue(waitUntil(5) { app.buttons["Send to Claude"].isEnabled }, "typing keeps the card from settling")
    picture("6-own-words")
    scroll(toTheWhole: "Send to Claude")
    XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard went away")
    sleep(1)
    picture("6-own-words-end")
    app.swipeDown()

    open("emoji option")
    XCTAssertTrue(
      text("\u{2764}⟨U+FE0F⟩").waitForExistence(timeout: 30), "the emoji's selector isn't drawn as its code")
    sleep(1)
    picture("8-emoji-option")

    open("asks permission")
    XCTAssertTrue(text("Claude asks for permission in the terminal.").waitForExistence(timeout: 60), "no notice")
    XCTAssertFalse(app.buttons["Send to Claude"].exists)
    sleep(1)
    picture("7-no-buttons")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("failed") }
  }

  private var ownWords: XCUIElement {
    let named = NSPredicate(format: "label == %@ OR placeholderValue == %@", "Your own words", "Your own words")
    return app.descendants(matching: .any).matching(named).firstMatch
  }

  /// An option's button reads what it draws: its label, then its description.
  private func option(_ label: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ", ")).firstMatch
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private var card: XCUIElement { app.scrollViews.element(boundBy: max(app.scrollViews.count - 1, 0)) }

  private func scroll(until isThere: () -> Bool) {
    for _ in 0..<24 where !isThere() {
      let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
      let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
      low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .default, thenHoldForDuration: 0.1)
    }
  }

  private func scroll(toTheWhole label: String) {
    let button = app.buttons[label]
    let isWhole = { button.exists && button.isHittable && button.frame.maxY <= self.card.frame.maxY }
    scroll(until: isWhole)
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
