import XCTest

/// Plays a video Claude named with real taps, paired with the Mac that drive-video.sh in the contract folder sets up.
@MainActor
final class VideoUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let title = "the greeting on video"

  override func setUp() async throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 90), "the projects never came")
    tap(app.staticTexts[title].firstMatch)
  }

  override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

  func testAVideoIsPausedMovedThroughTurnedAndClosed() throws {
    tap(file("greeting.mov"))
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 30))
    sleep(5)
    picture("2-playing-upright")

    showControls()
    picture("3-controls-upright")
    tap(app.buttons["Pause"])
    XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "it doesn't pause")
    picture("3-paused-upright")

    let place = app.sliders.firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 10), "\(app.debugDescription)")
    let before = "\(place.value ?? "")"
    place.adjust(toNormalizedSliderPosition: 0.8)
    sleep(2)
    XCTAssertNotEqual("\(place.value ?? "")", before, "it can't be moved through")
    picture("3-moved-upright")

    XCUIDevice.shared.orientation = .landscapeLeft
    sleep(2)
    showControls()
    picture("3-paused-landscape")
    tap(app.buttons["Play"])
    sleep(5)
    picture("2-playing-landscape")

    showControls()
    tap(app.buttons["Fullscreen Button"])
    XCTAssertTrue(waitUntil(10) { !self.app.buttons["Done"].exists }, "\(app.debugDescription)")
    sleep(2)
    picture("2-full-screen-landscape")
    showControls()
    tap(app.buttons["Close Button"])

    tap(app.buttons["Done"])
    XCTAssertTrue(waitUntil(10) { !self.app.buttons["Done"].exists }, "it doesn't close")

    tap(file("greeting-wide.mp4"))
    sleep(7)
    picture("4-wide-playing-landscape")
    tap(app.buttons["Done"])

    let rate = try XCTUnwrap(environment["KAGE_UI_BENCH"]) + "/rate"
    try "30000".write(toFile: rate, atomically: true, encoding: .utf8)
    tap(file("greeting-wide.mp4"))
    XCTAssertTrue(app.activityIndicators["Loading video"].waitForExistence(timeout: 30), "\(app.debugDescription)")
    sleep(1)
    picture("6-loading-landscape")
    try FileManager.default.removeItem(atPath: rate)
    XCTAssertTrue(
      waitUntil(30) { !self.app.activityIndicators["Loading video"].exists }, "it goes on saying that it loads")
    tap(app.buttons["Done"])
  }

  private func file(_ name: String) -> XCUIElement {
    app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
  }

  private func showControls() {
    let controls = [app.buttons["Pause"], app.buttons["Play"]]
    guard !controls.contains(where: { $0.exists && $0.isHittable }) else { return }
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
    XCTAssertTrue(waitUntil(5) { controls.contains { $0.exists && $0.isHittable } }, "\(app.debugDescription)")
  }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitUntil(60) { element.exists && element.isHittable }, "\(app.debugDescription)")
    element.tap()
  }

  private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if condition() { return true }
      usleep(300_000)
    }
    return condition()
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"], let device = environment["KAGE_UI_DEVICE"] else { return }
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
