import XCTest

/// Writes to made-up Claudes with real taps, paired with the Mac that chat-send-shots.sh in the contract folder sets
/// up. That script answers Face ID, drops connections and takes the typing key away when asked through files.
@MainActor
final class ChatSendUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts["friendlier greeting"].firstMatch.waitForExistence(timeout: 90), "no projects came")
  }

  func testWritingToClaudeAndEveryWayAMessageCanEnd() throws {
    open("friendlier greeting")
    XCTAssertTrue(box.waitForExistence(timeout: 30), "the chat has no message box")
    picture("1-chat")
    write("Yes please, for both")
    picture("2-written")
    tap(app.buttons["Send"])
    picture("3-sent")
    XCTAssertTrue(line("Yes please, for both").waitForExistence(timeout: 10), "the message isn't in the chat")
    XCTAssertTrue(app.staticTexts["Sending…"].waitForNonExistence(timeout: 30), "the message never showed")
    picture("4-in-the-chat")
    write("Then also:\n- a test for the evening\n- one without a name\n- one for names with spaces")
    picture("5-several-lines")
    tap(app.buttons["Send"])
    XCTAssertTrue(app.staticTexts["Sending…"].waitForNonExistence(timeout: 30), "the second message never showed")

    open("slow machine")
    write("Rename the file too")
    tap(app.buttons["Send"])
    XCTAssertTrue(app.staticTexts["Sending…"].waitForExistence(timeout: 10))
    sleep(2)
    picture("6-sending")
    ask("drop-connections")
    XCTAssertTrue(line("May have arrived").waitForExistence(timeout: 60), "a lost connection isn't told")
    picture("7-may-have-arrived")

    open("asks something")
    write("Yes, do it")
    tap(app.buttons["Send"])
    XCTAssertTrue(line("Not sent: Claude is waiting").waitForExistence(timeout: 60), "the question isn't told")
    XCTAssertEqual(box.value as? String, "Yes, do it")
    picture("8-claude-waits")

    open("asks halfway")
    write("Use this text:\nGood evening,\nnice to see you\nagain today")
    tap(app.buttons["Send"])
    XCTAssertTrue(line("Not sent. This text").waitForExistence(timeout: 60), "the prompt's text isn't told")
    picture("9-stands-in-the-prompt")
    tap(app.buttons["Open Terminal"])
    XCTAssertTrue(app.buttons["Show Chat"].waitForExistence(timeout: 20))
    tap(app.buttons["Show Chat"])

    open("stops after a key")
    write("Yes, go on")
    tap(app.buttons["Send"])
    XCTAssertTrue(line("Not sent: Claude is waiting").waitForExistence(timeout: 60), "the question isn't told")
    XCTAssertTrue(text("may stand in the prompt").exists, "what the keys may have left isn't told")
    picture("b-keys-only")

    ask("spoil-marks")
    open("two thoughts")
    write("And the tests")
    tap(app.buttons["Send"])
    XCTAssertTrue(line("Not sent: Kage can't read or save").waitForExistence(timeout: 60), "the lost mark isn't told")
    picture("c-mark-unknown")
    ask("mend-marks")

    open("empty lines")
    write("And the docs")
    tap(app.buttons["Send"])
    XCTAssertTrue(
      line("Not sent: Claude's prompt on the Mac holds").waitForExistence(timeout: 60), "white space isn't told")
    XCTAssertEqual(box.value as? String, "And the docs")
    picture("d-white-space")

    ask("take-typing-key")
    ask("drop-connections")
    _ = line("Not live").waitForExistence(timeout: 5)
    XCTAssertTrue(line("Not live").waitForNonExistence(timeout: 60), "the Mac never came back")
    open("friendlier greeting")
    sleep(5)
    write("hello")
    tap(app.buttons["Send"])
    XCTAssertTrue(line("Not sent. Typing is off").waitForExistence(timeout: 60), "a device that only views isn't told")
    picture("a-view-only")
    ask("give-typing-key")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("failed") }
  }

  private var box: XCUIElement { app.textViews["Message"].firstMatch }

  private func line(_ beginning: String) -> XCUIElement {
    let says = NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", beginning, beginning)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      tap(app.navigationBars.buttons.element(boundBy: 0))
    }
    let row = app.staticTexts[title].firstMatch
    for _ in 0..<6 where !(row.waitForExistence(timeout: 10) && row.isHittable) { app.swipeUp() }
    tap(row)
    XCTAssertTrue(box.waitForExistence(timeout: 30), "\(title) has no message box")
  }

  private func write(_ text: String) {
    tap(box)
    box.typeText(text)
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
