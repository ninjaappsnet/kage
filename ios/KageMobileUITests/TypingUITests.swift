import XCTest

/// Types into a real session with real taps, paired with the Mac that typing-shots.sh in the contract folder sets up.
/// That script answers Face ID, drops connections and takes the typing key away when asked through files.
@MainActor
final class TypingUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let title = "make the greeting friendlier"

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 90), "the projects never came")
    tap(app.staticTexts[title].firstMatch)
  }

  func testTypingIsPossibleAtOnceAndEveryWayItIsOffSaysSoWithTheWayBack() throws {
    XCTAssertTrue(isReady(), "typing never became possible without another tap")
    picture("1-typing-possible")

    tap(app.buttons["Lock Typing"])
    XCTAssertTrue(app.buttons["Unlock Typing"].waitForExistence(timeout: 10))
    picture("2-locked")
    tap(app.buttons["Unlock Typing"])
    XCTAssertTrue(isReady(), "Face ID didn't unlock typing")

    tap(app.buttons["Tab Options"])
    XCTAssertTrue(app.buttons["Fit to This Screen"].waitForExistence(timeout: 10))
    picture("3-menu")
    let before = try size()
    tap(app.buttons["Fit to This Screen"])
    XCTAssertTrue(waitUntil(30) { (try? self.size()) != before }, "the session kept its size")
    sleep(2)
    picture("4-fitted")
    XCTAssertTrue(app.alerts.allElementsBoundByIndex.isEmpty)

    ask("drop-connections")
    XCTAssertTrue(app.buttons["Resume Typing"].waitForExistence(timeout: 60), "a dropped connection isn't shown")
    sleep(8)
    XCTAssertTrue(app.buttons["Resume Typing"].exists, "typing went on by itself")
    picture("5-paused")
    tap(app.buttons["Resume Typing"])
    XCTAssertTrue(isReady(), "Resume didn't connect again")

    ask("take-typing-key")
    ask("drop-connections")
    tap(app.buttons["Resume Typing"])
    XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: 60), "the refusal isn't shown")
    sleep(8)
    picture("6-view-only")
    ask("give-typing-key")
    tap(app.buttons["Try Again"])
    XCTAssertTrue(isReady(), "Try Again didn't connect")
  }

  private func isReady() -> Bool {
    let key = app.buttons["Return"].firstMatch
    return waitUntil(60) { key.exists && key.isEnabled }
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

  private var bench: URL { URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent") }

  /// Returns once the script has done it.
  private func ask(_ name: String) {
    let file = bench.appendingPathComponent(name)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "nobody does \(name)")
  }

  /// The session's own size on the Mac.
  private func size() throws -> String { try String(contentsOf: bench.appendingPathComponent("size"), encoding: .utf8) }

  /// The Simulator has a hardware keyboard and still shows the one on the screen, which covers half of it. At large
  /// text the button that hides it is at the end of the row of keys.
  private func hideKeyboard() {
    let hide = app.buttons["Hide Keyboard"].firstMatch
    guard hide.waitForExistence(timeout: 4) else { return }
    let keys = app.buttons["Escape"].firstMatch
    if !hide.isHittable, keys.exists { keys.swipeLeft() }
    tap(hide)
    XCTAssertTrue(waitUntil(10) { !hide.exists }, "the keyboard stays")
    if keys.exists { app.buttons["Return"].firstMatch.swipeRight() }
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    hideKeyboard()
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let look = environment["KAGE_UI_LOOK"] ?? "light"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
