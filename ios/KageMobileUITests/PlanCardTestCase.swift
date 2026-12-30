import XCTest

/// The real app with real taps in front of made-up plans of Claude, paired with the Mac a script in the contract folder
/// sets up. That script answers Face ID and lists the plans in its fake Kage. No Claude runs.
@MainActor
class PlanCardTestCase: XCTestCase {
  let app = XCUIApplication()
  let environment = ProcessInfo.processInfo.environment
  let mine = "Leave the second step out."

  override func setUp() async throws {
    continueAfterFailure = false
    for _ in 0..<3 {
      app.launch()
      if app.firstHeading.waitForExistence(timeout: 45) { return }
    }
    picture("no-projects")
    XCTFail("no projects came")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("plan-failed") }
  }
}

extension PlanCardTestCase {
  func turn(to orientation: UIDeviceOrientation) {
    XCUIDevice.shared.orientation = orientation
    sleep(3)
  }

  var isKeyboardUp: Bool {
    let keyboard = app.keyboards.firstMatch
    return keyboard.exists && keyboard.frame.minY < app.frame.height - 100
  }

  var sendBack: XCUIElement { app.buttons["Send Back"] }

  var field: XCUIElement {
    let kinds = [XCUIElement.ElementType.textView, .textField].map(\.rawValue)
    let named = NSPredicate(format: "label == %@ AND elementType IN %@", "Tell Claude what to change", kinds)
    return app.descendants(matching: .any).matching(named).firstMatch
  }

  func openPlan(_ title: String) {
    open(title)
    XCTAssertTrue(field.waitForExistence(timeout: 30), "no card")
    XCTAssertTrue(sendBack.exists && !sendBack.isEnabled, "it goes back without a word")
    XCTAssertTrue(app.textViews["Message"].firstMatch.waitForExistence(timeout: 90), "the chat didn't come")
    sleep(2)
  }

  func write(_ words: String) {
    tap(field)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the keyboard didn't come")
    field.typeText(words)
    XCTAssertTrue(waitUntil(10) { self.sendBack.isEnabled }, "it can't be sent back")
    sleep(1)
  }

  func scroll(to part: String) {
    let last = text(part)
    for _ in 0..<30 where !(last.exists && last.isHittable) {
      for _ in 0..<5 { flick() }
      sleep(1)
    }
    XCTAssertTrue(last.isHittable, "the end isn't in sight")
  }

  /// Looking an element up among hundreds of lines holds the app up until its connections are given up.
  func connectsAgain() { sleep(20) }

  /// By places on the screen, because looking an element up among hundreds of lines takes seconds.
  func flick() {
    let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
    let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
    low.press(forDuration: 0.02, thenDragTo: high, withVelocity: 6000, thenHoldForDuration: 0)
  }

  var card: XCUIElement {
    let foot = sendBack.frame.minY
    let above = app.scrollViews.allElementsBoundByIndex.last { $0.frame.maxY <= foot }
    return above ?? app.scrollViews.firstMatch
  }

  func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  /// Returns once the script has done it.
  func ask(_ name: String) {
    let bench = URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent")
    let file = bench.appendingPathComponent(name)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "nobody does \(name)")
  }

  func open(_ title: String) {
    let isInTab = app.buttons["Show Terminal"].exists || app.buttons["Show Chat"].exists
    if UIDevice.current.userInterfaceIdiom == .phone, isInTab {
      tap(app.navigationBars.buttons.element(boundBy: 0))
    }
    let row = app.staticTexts[title].firstMatch
    let clear = app.frame.insetBy(dx: 0, dy: 130)
    for turn in 0..<40 {
      let isThere = row.waitForExistence(timeout: turn == 0 ? 10 : 1)
      if isThere, clear.contains(row.frame) { break }
      drag(up: isThere ? row.frame.midY > clear.midY : turn < 20)
    }
    tap(row)
  }

  /// Holds still at its end, so that the list doesn't run on past a row.
  func drag(up: Bool) {
    let side = UIDevice.current.userInterfaceIdiom == .pad ? 0.2 : 0.5
    let low = app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.7))
    let high = app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.35))
    let (start, end) = up ? (low, high) : (high, low)
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
  }

  func tap(_ element: XCUIElement) {
    let isThere = waitUntil(60) { element.exists && element.isHittable && element.isEnabled }
    XCTAssertTrue(isThere, "\(element) never became tappable")
    element.tap()
  }

  func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if condition() { return true }
      sleep(1)
    }
    return condition()
  }

  func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let look = environment["KAGE_UI_LOOK"] ?? "light"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name)-\(look).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
