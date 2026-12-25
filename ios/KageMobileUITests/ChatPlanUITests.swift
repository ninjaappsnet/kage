import XCTest

/// Reads made-up plans of Claude and sends them back with real taps, paired with the Mac that plan-card-shots.sh in the
/// contract folder sets up. That script answers Face ID and lists the plans in its fake Kage. No Claude runs.
@MainActor
final class ChatPlanUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let mine = "Leave the second step out."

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

  func testReadingAPlanToItsEnd() throws {
    openPlan("ten lines")
    XCTAssertTrue(field.isHittable && app.textViews["Message"].firstMatch.isHittable, "a field is out of sight")
    picture("1-ten-lines")

    openPlan("three hundred lines")
    picture("2-three-hundred-lines")
    for _ in 0..<3 { flick() }
    sleep(1)
    picture("2-three-hundred-lines-middle")
    scroll(to: "let part = Parser.part(25)")
    connectsAgain()
    picture("2-three-hundred-lines-end")
    write(mine)
    XCTAssertTrue(sendBack.isHittable && field.isHittable, "the foot is out of sight over the keyboard")
    connectsAgain()
    picture("4-typing")

    openPlan("hidden characters")
    picture("3-hidden-characters")
    scroll(to: "runs once.")
    picture("3-hidden-characters-end")
  }

  func testSendingAPlanBack() throws {
    openPlan("a plan sent back")
    write(mine)
    tap(sendBack)
    let sent = text("Sent to Claude. It goes on with your words.")
    let done = app.buttons["Done"]
    XCTAssertTrue(waitUntil(60) { done.exists && done.isHittable }, "the card didn't close")
    XCTAssertTrue(sent.isHittable, "it wasn't sent")
    sleep(8)
    picture("5-sent")
    tap(app.buttons["Done"])

    openPlan("a plan that closed")
    write(mine)
    ask("close-a-plan-that-closed")
    let unsent = text("No longer open. Nothing was sent. Your words are still here to copy.")
    XCTAssertTrue(waitUntil(30) { unsent.exists && self.app.buttons["Copy"].isHittable }, "the closed card isn't there")
    sleep(8)
    picture("6-closed")
    app.buttons["Copy"].tap()
    XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5), "nothing says that it was copied")
    picture("6-copied")
    tap(app.buttons["Done"])
    XCTAssertTrue(waitUntil(10) { !self.app.buttons["Done"].exists }, "the card stays")
  }

  func testWordsThatStayAndWordsThatCannotGo() throws {
    openPlan("come back")
    write(mine)
    let isInSight = app.buttons["Open Terminal"].firstMatch.isHittable
    tap(app.buttons[isInSight ? "Open Terminal" : "Show Terminal"].firstMatch)
    tap(app.buttons["Show Chat"])
    XCTAssertTrue(waitUntil(30) { self.field.exists && self.field.value as? String == self.mine }, "the words are gone")
    sleep(2)
    picture("8-come-back")

    openPlan("too many words")
    UIPasteboard.general.string = String(repeating: "word ", count: 801)
    tap(field)
    field.press(forDuration: 1.2)
    tap(app.menuItems["Paste"])
    XCTAssertTrue(text("Too long to send: at most 4,000 characters.").waitForExistence(timeout: 20), "no reason")
    XCTAssertFalse(sendBack.isEnabled)
    sleep(6)
    picture("9-too-many-words")

    open("too long")
    XCTAssertTrue(text("This plan is too long to show here.").waitForExistence(timeout: 30), "the sentence isn't there")
    XCTAssertFalse(sendBack.exists)
    sleep(2)
    picture("7-too-long")
  }

  func testWhereTheSentenceStandsUnderTheTitle() throws {
    defer { XCUIDevice.shared.orientation = .portrait }
    openPlan("ten lines")
    picture("10-card")
    turn(to: .landscapeLeft)
    picture("10-on-its-side")
    let message = app.textViews["Message"].firstMatch
    XCTAssertTrue(message.isHittable, "the message box is away before anybody types")
    sendBack.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertFalse(waitUntil(2) { self.app.keyboards.firstMatch.exists }, "Send Back's side of the row starts typing")
    let above = CGVector(dx: 0, dy: -20)
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(above).tap()
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(waitUntil(10) { keyboard.exists && keyboard.frame.minY < self.app.frame.height - 100 }, "no keyboard")
    field.typeText(mine)
    sleep(2)
    picture("10-on-its-side-typing")
    let rest = message.exists && message.isHittable ? [message.frame] : []
    let end = ([keyboard.frame] + rest).map(\.minY).min() ?? 0
    for part in [field, sendBack] {
      XCTAssertGreaterThanOrEqual(part.frame.minY, app.navigationBars.firstMatch.frame.maxY, "\(part) is cut")
      XCTAssertLessThanOrEqual(part.frame.maxY, end, "\(part) is cut")
      XCTAssertTrue(part.isHittable && part.isEnabled, "\(part) takes no tap")
    }
    let isPad = UIDevice.current.userInterfaceIdiom == .pad
    XCTAssertEqual(message.exists && message.isHittable, isPad, "the message box goes on a phone and stays on an iPad")
    turn(to: .portrait)
    XCTAssertTrue(sendBack.isHittable && field.isHittable, "the foot is out of sight over the keyboard")
    XCTAssertTrue(message.isHittable, "the message box isn't back")
    picture("10-typing")
    tap(app.keyboards.buttons["Return"].firstMatch)
    field.typeText("Then test it.")
    let words = "\(mine)\nThen test it."
    XCTAssertTrue(waitUntil(10) { self.field.value as? String == words }, "Return made no line: \(field.value ?? "")")
    sleep(3)
    XCTAssertTrue(field.value as? String == words && sendBack.isEnabled, "Return sent the words")
  }

  func testWordsTooLargeForTheMac() throws {
    openPlan("too many words")
    UIPasteboard.general.string = String(repeating: "👩‍👩‍👧‍👦", count: 4_000)
    tap(field)
    field.press(forDuration: 1.2)
    tap(app.menuItems["Paste"])
    XCTAssertTrue(text("Too long to send. Shorten the text.").waitForExistence(timeout: 20), "no reason")
    XCTAssertFalse(sendBack.isEnabled)
    sleep(6)
    picture("9-too-large-words")
    defer { XCUIDevice.shared.orientation = .portrait }
    turn(to: .landscapeLeft)
    // With this many emoji the app stands still while it turns, and iOS may take the keyboard away.
    if !waitUntil(3, { self.isKeyboardUp }) { tap(field) }
    XCTAssertTrue(waitUntil(20) { self.isKeyboardUp }, "no keyboard")
    XCTAssertTrue(field.isHittable && !sendBack.isEnabled, "the field is out of sight")
    picture("9-on-its-side-too-large-words")
    let low = sendBack.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
    low.press(forDuration: 0.05, thenDragTo: low.withOffset(CGVector(dx: 0, dy: -90)))
    sleep(1)
    picture("9-on-its-side-too-large-words-scrolled")
    XCTAssertTrue(app.keyboards.firstMatch.frame.minY < app.frame.height - 100, "scrolling put the keyboard away")
    XCTAssertTrue(text("Too long to send. Shorten the text.").isHittable, "the reason can't be reached")
  }

  private func turn(to orientation: UIDeviceOrientation) {
    XCUIDevice.shared.orientation = orientation
    sleep(3)
  }

  private var isKeyboardUp: Bool {
    let keyboard = app.keyboards.firstMatch
    return keyboard.exists && keyboard.frame.minY < app.frame.height - 100
  }

  private var sendBack: XCUIElement { app.buttons["Send Back"] }

  private var field: XCUIElement {
    let kinds = [XCUIElement.ElementType.textView, .textField].map(\.rawValue)
    let named = NSPredicate(format: "label == %@ AND elementType IN %@", "Tell Claude what to change", kinds)
    return app.descendants(matching: .any).matching(named).firstMatch
  }

  private func openPlan(_ title: String) {
    open(title)
    XCTAssertTrue(field.waitForExistence(timeout: 30), "no card")
    XCTAssertTrue(sendBack.exists && !sendBack.isEnabled, "it goes back without a word")
    XCTAssertTrue(app.textViews["Message"].firstMatch.waitForExistence(timeout: 90), "the chat didn't come")
    sleep(2)
  }

  private func write(_ words: String) {
    tap(field)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the keyboard didn't come")
    field.typeText(words)
    XCTAssertTrue(waitUntil(10) { self.sendBack.isEnabled }, "it can't be sent back")
    sleep(1)
  }

  private func scroll(to part: String) {
    let last = text(part)
    for _ in 0..<30 where !(last.exists && last.isHittable) {
      for _ in 0..<5 { flick() }
      sleep(1)
    }
    XCTAssertTrue(last.isHittable, "the end isn't in sight")
  }

  /// Looking an element up among hundreds of lines holds the app up until its connections are given up.
  private func connectsAgain() { sleep(20) }

  /// By places on the screen, because looking an element up among hundreds of lines takes seconds.
  private func flick() {
    let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
    let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
    low.press(forDuration: 0.02, thenDragTo: high, withVelocity: 6000, thenHoldForDuration: 0)
  }

  private var card: XCUIElement {
    let foot = sendBack.frame.minY
    let above = app.scrollViews.allElementsBoundByIndex.last { $0.frame.maxY <= foot }
    return above ?? app.scrollViews.firstMatch
  }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  /// Returns once the script has done it.
  private func ask(_ name: String) {
    let bench = URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent")
    let file = bench.appendingPathComponent(name)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    XCTAssertTrue(waitUntil(30) { !FileManager.default.fileExists(atPath: file.path) }, "nobody does \(name)")
  }

  private func open(_ title: String) {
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
  private func drag(up: Bool) {
    let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
    let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    let (start, end) = up ? (low, high) : (high, low)
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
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
