import XCTest

/// Looks at a made-up change that is too long for a card, beside a prompt without a reason, and goes on to the terminal
/// with a real tap, paired with the Mac that too-long-shots.sh in the contract folder sets up.
@MainActor
final class ChatTooLongUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let sentence = "This change is too long to show here. Kage's Settings on the Mac name the limits."

  override func setUp() async throws {
    continueAfterFailure = false
    for _ in 0..<3 {
      app.launch()
      if app.staticTexts["main"].firstMatch.waitForExistence(timeout: 45) { return }
    }
    picture("no-projects")
    XCTFail("no projects came")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("too-long-failed") }
  }

  func testAChangeThatIsTooLongSaysSoAndOffersTheTerminal() throws {
    open("no reason")
    XCTAssertTrue(openTerminal.waitForExistence(timeout: 30), "nothing offers the terminal")
    XCTAssertFalse(app.staticTexts[sentence].exists)
    sleep(2)
    picture("1-no-reason")

    open("too long")
    XCTAssertTrue(app.staticTexts[sentence].waitForExistence(timeout: 30), "the sentence isn't there")
    XCTAssertTrue(waitUntil(10) { self.openTerminal.isHittable }, "Open Terminal isn't in sight")
    XCTAssertFalse(app.buttons["Allow Once"].exists)
    sleep(2)
    picture("2-too-long")

    openTerminal.tap()
    XCTAssertTrue(app.buttons["Show Chat"].waitForExistence(timeout: 20), "the terminal didn't open")
    sleep(2)
    picture("3-terminal")
  }

  func testOpenTerminalAndTheFirstWordsStayInSightOverTheKeyboard() throws {
    open("too long")
    XCTAssertTrue(app.staticTexts[sentence].waitForExistence(timeout: 30), "the sentence isn't there")
    let box = app.textViews["Message"].firstMatch
    XCTAssertTrue(box.waitForExistence(timeout: 10), "the message box isn't there")
    box.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the keyboard didn't come")
    sleep(2)
    picture("4-keyboard")
    XCTAssertTrue(openTerminal.isHittable, "Open Terminal isn't in sight")
  }

  private var openTerminal: XCUIElement { app.buttons["Open Terminal"].firstMatch }

  private func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      app.navigationBars.buttons.element(boundBy: 0).tap()
    }
    let row = app.staticTexts[title].firstMatch
    let clear = app.frame.insetBy(dx: 0, dy: 130)
    for turn in 0..<20 {
      if row.waitForExistence(timeout: turn == 0 ? 10 : 1), clear.contains(row.frame) { break }
      if turn < 10 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
    }
    XCTAssertTrue(waitUntil(20) { row.exists && row.isHittable }, "\(title) isn't in sight")
    row.tap()
  }

  private func waitUntil(_ seconds: TimeInterval, _ isSo: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      if isSo() { return true }
      usleep(200_000)
    }
    return isSo()
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"], let look = environment["KAGE_UI_LOOK"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let file = URL(filePath: folder).appending(path: "\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
