import XCTest

/// Reads a long made-up command and a long made-up plan of Claude to their end with fast flicks of a finger, paired
/// with the Mac that flick-tests.sh in the contract folder sets up. That script answers Face ID and lists both in its
/// fake Kage. Nothing runs, the command is never allowed and the plan never approved.
@MainActor
final class ChatFlickUITests: XCTestCase {
  private static let unshown =
    "Some lines above weren't on the screen yet. Scroll up through them, then back down."

  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    for _ in 0..<3 {
      app.launch()
      if app.firstHeading.waitForExistence(timeout: 45) { return }
    }
    picture("no-projects")
    XCTFail("no projects came")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("flick-failed") }
    XCUIDevice.shared.orientation = .portrait
  }

  func testFlicksToTheEndTurnAllowOnceOn() throws { try flicksToTheEnd("upright") }

  func testFlicksToTheEndOnItsSideTurnAllowOnceOn() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    sleep(3)
    try flicksToTheEnd("on-its-side")
  }

  func testFlicksToTheEndTurnApproveOn() throws {
    try flicksToTheEnd("plan-upright", "long plan", "Approve · Auto Mode")
  }

  func testFlicksToTheEndOnItsSideTurnApproveOn() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    sleep(3)
    try flicksToTheEnd("plan-on-its-side", "long plan", "Approve · Auto Mode")
  }

  private func flicksToTheEnd(_ name: String, _ tab: String = "long command", _ button: String = "Allow Once") throws {
    open(tab)
    let allow = app.buttons[button]
    XCTAssertTrue(allow.waitForExistence(timeout: 30), "no card")
    XCTAssertTrue(app.textViews["Message"].firstMatch.waitForExistence(timeout: 90), "the chat didn't come")
    sleep(2)
    XCTAssertFalse(allow.isEnabled, "it can be allowed at its first line")
    let place = card.frame
    let isAtTheEnd = { allow.isHittable && allow.frame.maxY <= place.maxY }
    var bursts = 0
    while !isAtTheEnd(), bursts < 40 {
      bursts += 1
      for _ in 0..<5 { flick(in: place) }
      XCTAssertFalse(words.exists, "the words came while a finger read down, after \(bursts * 5) flicks")
    }
    XCTAssertTrue(isAtTheEnd(), "\(allow.frame) is out of sight after \(bursts * 5) flicks, the card is at \(place)")
    XCTAssertTrue(waitUntil(10) { allow.isEnabled }, "it can't be allowed after every line was flicked past")
    XCTAssertFalse(words.exists, "the words are there at the end")
    picture("flicked-\(name)")
  }

  /// By places on the screen, because looking an element up between two flicks would let the card come to rest.
  private func flick(in place: CGRect) {
    let corner = app.coordinate(withNormalizedOffset: .zero)
    let low = corner.withOffset(CGVector(dx: place.midX, dy: place.minY + place.height * 0.85))
    let high = corner.withOffset(CGVector(dx: place.midX, dy: place.minY + place.height * 0.1))
    low.press(forDuration: 0.02, thenDragTo: high, withVelocity: 6000, thenHoldForDuration: 0)
  }

  /// By places on the screen, because a swipe on the app misses it while the phone is on its side.
  private func drag(up: Bool) {
    let list = app.collectionViews.firstMatch.frame
    let corner = app.coordinate(withNormalizedOffset: .zero)
    let low = corner.withOffset(CGVector(dx: list.midX, dy: list.minY + list.height * 0.7))
    let high = corner.withOffset(CGVector(dx: list.midX, dy: list.minY + list.height * 0.4))
    let (start, end) = up ? (low, high) : (high, low)
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
  }

  private var words: XCUIElement { app.staticTexts[Self.unshown].firstMatch }

  /// A plan's foot has a scroll view of its own.
  private var card: XCUIElement {
    let foot = app.buttons["Send Back"]
    let end = foot.exists ? foot.frame.minY : .infinity
    return app.scrollViews.allElementsBoundByIndex.last { $0.frame.maxY <= end } ?? app.scrollViews.firstMatch
  }

  private func open(_ title: String) {
    let row = app.staticTexts[title].firstMatch
    for turn in 0..<16 where !(row.waitForExistence(timeout: turn == 0 ? 10 : 2) && row.isHittable) {
      drag(up: turn < 8)
    }
    XCTAssertTrue(waitUntil(60) { row.exists && row.isHittable }, "\(title) never became tappable")
    row.tap()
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
