import XCTest

/// Sends a text that is too long from the terminal's message box with real taps, paired with the Mac that
/// long-paste-shots.sh in the contract folder sets up. That script answers Face ID.
@MainActor
final class LongPasteUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let title = "make the greeting friendlier"
  private let words =
    "Too long, so nothing was typed: at most 100,000 characters at once, fewer with accents or emoji."

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 90), "the projects never came")
    tap(app.staticTexts[title].firstMatch)
  }

  func testATextThatIsTooLongStaysInTheBoxUnderTheWords() throws {
    let key = app.buttons["Return"].firstMatch
    XCTAssertTrue(waitUntil(60) { key.exists && key.isEnabled }, "typing never became possible")
    let line = "Please read this log and tell me what went wrong.\n"
    UIPasteboard.general.string = String(repeating: line, count: 100_000 / line.utf8.count + 1)
    let box = app.textViews["Message"].firstMatch
    tap(box)
    box.press(forDuration: 1.2)
    tap(app.menuItems["Paste"].firstMatch)
    XCTAssertTrue(waitUntil(30) { (box.value as? String)?.hasPrefix("Please read") == true }, "nothing was pasted")
    tap(app.buttons["Send"].firstMatch)
    XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 10), "the refusal isn't shown")
    XCTAssertEqual((box.value as? String)?.hasPrefix("Please read"), true, "the text left the box")
    picture("1-refused-keyboard")
    hideKeyboard()
    picture("2-refused")
    tap(app.buttons["Lock Typing"])
    XCTAssertTrue(app.buttons["Unlock Typing"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts[words].exists, "the words went with the lock")
    picture("3-refused-locked")
  }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitUntil(60) { element.exists && element.isHittable }, "\(element) never became tappable")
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

  /// At large text the button that hides the keyboard is at the end of the row of keys.
  private func hideKeyboard() {
    let hide = app.buttons["Hide Keyboard"].firstMatch
    guard hide.waitForExistence(timeout: 4) else { return }
    if !hide.isHittable { app.buttons["Escape"].firstMatch.swipeLeft() }
    tap(hide)
    XCTAssertTrue(waitUntil(10) { !hide.exists }, "the keyboard stays")
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    sleep(1)
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let look = environment["KAGE_UI_LOOK"] ?? "light"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
