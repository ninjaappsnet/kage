import XCTest

/// Writes to a made-up Claude over the files its conversation names with real taps, paired with the Mac that
/// reply-shots.sh in the contract folder sets up. That script answers Face ID and says when Claude asks something.
@MainActor
final class NamedReplyUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let title = "two greetings"

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 90), "no projects came")
    tap(app.staticTexts[title].firstMatch)
    XCTAssertTrue(box.waitForExistence(timeout: 30), "the chat has no message box")
  }

  func testLookingAndWritingAtTheSameTime() throws {
    tap(file("two greetings.png"))
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 30))
    XCTAssertTrue(app.buttons["Insert Path"].waitForExistence(timeout: 10), "the file has no message box")
    sleep(2)
    picture("1-picture")
    tap(box)
    box.typeText("Make the left one in")
    sleep(1)
    picture("2-picture-keyboard")
    tap(app.buttons["Insert Path"])
    box.typeText("bigger")
    let written = box.value as? String ?? ""
    XCTAssertTrue(written.hasSuffix("pictures/two greetings.png` bigger"), written)
    picture("3-path")
    tap(onTop("Send"))
    XCTAssertTrue(waitUntil(60) { (self.box.value as? String ?? "").isEmpty }, "the message stays in the box")
    picture("4-sent")
    XCTAssertTrue(app.staticTexts["Sent"].waitForExistence(timeout: 30), "the file doesn't say that it is sent")
    picture("5-arrived")
    tap(app.buttons["Done"])
    XCTAssertTrue(text("Make the left one in").waitForExistence(timeout: 30), "the message isn't in the chat")
    picture("6-in-the-chat")
  }

  func testTheWholeFileCanBeScrolledIntoViewWithTheKeyboardUp() throws {
    tap(file("notes.txt"))
    XCTAssertTrue(text("line 1 of the notes").waitForExistence(timeout: 30))
    picture("7-text")
    tap(box)
    box.typeText("The last line is wrong")
    sleep(1)
    picture("8-text-keyboard")
    let last = text("the very last line")
    let isWhole = { last.exists && last.isHittable && last.frame.maxY <= self.box.frame.minY }
    for _ in 0..<120 where !isWhole() {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
    }
    XCTAssertTrue(last.exists && last.isHittable, "the box hides the end of the file")
    XCTAssertLessThanOrEqual(last.frame.maxY, box.frame.minY, "the box lies over the end of the file")
    picture("9-text-end")
  }

  func testAQuestionIsToldOverTheFileAndAnsweredInTheChat() throws {
    tap(file("pictures"))
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 30))
    ask("claude-asks")
    XCTAssertTrue(text("Claude asks you something").waitForExistence(timeout: 30), "the question isn't told")
    XCTAssertFalse(text("The left one").isHittable, "the question can be answered over the file")
    sleep(1)
    picture("a-asks")
    tap(box)
    box.typeText("Wait")
    sleep(1)
    picture("b-asks-keyboard")
    let showChat = app.buttons["Show Chat"]
    let notice = app.scrollViews.containing(.button, identifier: "Show Chat").firstMatch
    for _ in 0..<6 where !showChat.isHittable { notice.swipeUp(velocity: .slow) }
    tap(showChat)
    XCTAssertTrue(text("Which greeting shall I keep?").waitForExistence(timeout: 30), "the chat doesn't show it")
    XCTAssertEqual(box.value as? String, "Wait")
    picture("c-asks-in-the-chat")
    ask("claude-is-done")
  }

  func testAFileWhosePathCanNotBeInsertedSaysWhy() throws {
    tap(file("pictures"))
    tap(app.staticTexts["greeting {draft}.txt"].firstMatch)
    XCTAssertTrue(text("The path can't be inserted").waitForExistence(timeout: 30), "nothing says why")
    XCTAssertFalse(app.buttons["Insert Path"].firstMatch.isEnabled)
    picture("d-no-path")
  }

  override func tearDown() async throws {
    guard (testRun?.totalFailureCount ?? 0) > 0 else { return }
    picture("failed")
    ask("claude-is-done")
  }

  private var box: XCUIElement { app.textViews["Message"].firstMatch }

  /// The chat under the file has a button of the same name, and XCTest lists both.
  private func onTop(_ button: String) -> XCUIElement {
    let buttons = app.buttons.matching(identifier: button)
    _ = waitUntil(60) { buttons.allElementsBoundByIndex.contains { $0.isHittable && $0.isEnabled } }
    return buttons.allElementsBoundByIndex.first { $0.isHittable && $0.isEnabled } ?? buttons.firstMatch
  }

  private func file(_ name: String) -> XCUIElement {
    let row = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 30), "the chat doesn't name \(name)")
    for _ in 0..<4 where !row.isHittable { app.swipeDown(velocity: .slow) }
    for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
    return row
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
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

  /// Returns once the script has done it.
  private func ask(_ name: String) {
    let bench = URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent")
    let file = bench.appendingPathComponent(name)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "nobody does \(name)")
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let look = environment["KAGE_UI_LOOK"] ?? "light"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
