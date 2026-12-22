import XCTest

/// Takes pictures of Forget This Mac against a Mac that stops answering, paired with the bench forget-shots.sh in the
/// contract folder sets up. Skipped unless that script runs it.
@MainActor
final class ForgetUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    try XCTSkipIf(environment["KAGE_UI_FORGET"] == nil, "only forget-shots.sh runs this")
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(options.waitForExistence(timeout: 90), "the paired Mac never came")
    XCTAssertTrue(waitUntil(60) { self.options.isHittable }, "the projects stayed behind the app's Face ID")
    sleep(3)
  }

  func testForgettingAMacThatStoppedAnsweringSaysThisDeviceMayStillHaveAccess() {
    askToForget()
    picture("1-question")
    tap(app.alerts.buttons["Cancel"])
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 10))

    loseMac()
    askToForget()
    let confirmed = Date()
    tap(app.alerts.buttons["Forget This Mac"])
    picture("2-just-confirmed")
    let alert = app.alerts.matching(NSPredicate(format: "label BEGINSWITH %@", "This Device May Still Have Access"))
      .firstMatch
    if !alert.waitForExistence(timeout: 3) {
      picture("3-waiting")
      let waiting = app.descendants(matching: .any)
        .matching(NSPredicate(format: "label BEGINSWITH %@", "Forgetting ")).firstMatch
      XCTAssertTrue(waiting.exists, "nothing says that the Mac is being forgotten")
    }
    XCTAssertTrue(alert.waitForExistence(timeout: 240), "no word that this device may still have access")
    record("seconds from confirm to alert: \(Int(Date().timeIntervalSince(confirmed)))")
    sleep(1)
    picture("4-may-still-have-access")
    tap(alert.buttons["OK"])
    XCTAssertTrue(options.waitForNonExistence(timeout: 30), "the Mac is still listed")
    sleep(1)
    picture("5-forgotten")
  }

  private var options: XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Options for ")).firstMatch
  }

  private func askToForget() {
    tap(options)
    tap(app.buttons["Forget This Mac"].firstMatch)
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "Forget asked nothing")
    sleep(1)
  }

  private func loseMac() {
    let file = URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent").appendingPathComponent("lose-mac")
    XCTAssertNoThrow(try Data((environment["KAGE_UI_FORGET"] ?? "").utf8).write(to: file, options: .atomic))
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "the script did nothing")
  }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitUntil(20) { element.exists && element.isHittable }, "\(element) never became tappable")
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

  private func record(_ line: String) {
    guard let url = shot("times.txt") else { return }
    try? Data((line + "\n").utf8).write(to: url)
  }

  private func picture(_ name: String) {
    guard let url = shot("\(name).png") else { return }
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  private func shot(_ name: String) -> URL? {
    guard let folder = environment["KAGE_UI_SHOTS"], let look = environment["KAGE_UI_LOOK"] else { return nil }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    return URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(look)-\(name)")
  }
}
