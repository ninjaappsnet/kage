import XCTest

/// Starts made-up Claudes in an empty folder with real taps, paired with the Mac that start-shots.sh in the contract
/// folder sets up. That script answers Face ID and says when the last Claude asks something or is ready.
@MainActor
final class ChatStartUITests: XCTestCase {
  private let app = XCUIApplication()
  private let environment = ProcessInfo.processInfo.environment
  private let message = "Write a page about ninjas"

  override func setUp() async throws {
    continueAfterFailure = false
    app.launch()
    XCTAssertTrue(asksFirst.waitForExistence(timeout: 90), "no projects came")
  }

  func testStartingAConversationInAnEmptyFolder() throws {
    picture("1-projects")
    openNotes()
    XCTAssertTrue(newConversation.waitForExistence(timeout: 10), "the project's page doesn't offer it")
    sleep(1)
    picture("2-page")
    tap(newConversation)
    XCTAssertTrue(box.waitForExistence(timeout: 10), "there is nowhere to write")
    sleep(1)
    picture("3-box")
    write(message)
    picture("4-written")
    tap(app.buttons["Send"])
    XCTAssertTrue(text("Your message goes out as soon as Claude is ready.").waitForExistence(timeout: 60))
    sleep(1)
    picture("5-starting")
    ask("claude-asks")
    XCTAssertTrue(text("Claude asks something first").waitForExistence(timeout: 30), "the question isn't told")
    picture("6-asks")
    ask("claude-is-ready")
    XCTAssertTrue(text("Claude is starting…").waitForNonExistence(timeout: 30), "the chat never opened")
    XCTAssertTrue(
      app.staticTexts[message].firstMatch.waitForExistence(timeout: 30), "the message has no row in the chat")
    XCTAssertTrue(app.staticTexts["Sending…"].waitForNonExistence(timeout: 30), "the message never arrived")
    XCTAssertTrue(app.staticTexts[message].firstMatch.exists, "the message's row is gone")
    XCTAssertFalse((box.value as? String ?? "").contains(message), "the message is still in the box")
    picture("7-first-message")
  }

  func testTheTextStaysAndTheTerminalIsOneTapAwayWhenClaudeIsNotReadyWithinAMinute() throws {
    openNotes()
    tap(newConversation)
    XCTAssertTrue(box.waitForExistence(timeout: 10), "there is nowhere to write")
    write(message)
    tap(app.buttons["Send"])
    XCTAssertTrue(app.navigationBars["claude"].waitForExistence(timeout: 40), "the Mac never lists the new tab")
    ask("claude-asks")
    XCTAssertTrue(text("Nothing was sent. Claude asks something first").waitForExistence(timeout: 90), "it waits on")
    XCTAssertEqual(box.value as? String, message)
    picture("8-out-of-patience")
    tap(app.buttons["Open Terminal"].firstMatch)
    XCTAssertTrue(app.buttons["Show Chat"].waitForExistence(timeout: 20), "the terminal isn't one tap away")
    picture("9-terminal")
    tap(app.buttons["Show Chat"])
    ask("claude-is-ready")
    XCTAssertTrue(text("Nothing was sent. Tap Send to send it.").waitForExistence(timeout: 30), "it says nothing new")
    XCTAssertFalse(app.buttons["Open Terminal"].exists, "it still sends the person to the terminal")
    XCTAssertEqual(box.value as? String, message)
    XCTAssertTrue(app.buttons["Send"].isEnabled)
    sleep(1)
    picture("b-ready-after-the-wait")
  }

  /// Only with a bench that can keep the shell busy and lets the last Claude ask with a card.
  func testTheReasonInTheBoxFollowsTheChat() throws {
    try XCTSkipUnless(environment["KAGE_UI_BUSY_SHELL"] != nil, "this bench can't keep the shell busy")
    ask("shell-is-busy")
    openNotes()
    tap(newConversation)
    XCTAssertTrue(box.waitForExistence(timeout: 10), "there is nowhere to write")
    write(message)
    tap(app.buttons["Send"])
    XCTAssertTrue(text("Nothing was sent. The shell in this tab is still busy").waitForExistence(timeout: 100))
    showsOneWayToTheTerminal(gone: "asks something first")
    picture("c-shell-is-busy")
    ask("shell-goes-on")
    ask("claude-asks")
    XCTAssertTrue(text("Nothing was sent. Claude asks something first").waitForExistence(timeout: 30), "an old reason")
    showsOneWayToTheTerminal(gone: "still busy")
    picture("d-then-it-asks")
    ask("claude-asks-in-a-card")
    XCTAssertTrue(app.buttons["Send to Claude"].waitForExistence(timeout: 30), "there is no card")
    XCTAssertTrue(text("Nothing was sent. Tap Send once Claude is ready.").waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Open Terminal"].waitForNonExistence(timeout: 10), "the card isn't the only way")
    XCTAssertFalse(text("asks something first").exists, "it still gives a reason")
    XCTAssertEqual(box.value as? String, message)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard is in the way")
    sleep(1)
    picture("e-asks-in-a-card")
    scrollCard(to: text("Which colour should the page have?"))
    picture("h-the-question-of-the-card")
    scrollCard(to: app.buttons["Send to Claude"])
    picture("i-the-end-of-the-card")
    ask("claude-is-ready")
    XCTAssertTrue(text("Nothing was sent. Tap Send to send it.").waitForExistence(timeout: 30), "it says nothing new")
    XCTAssertFalse(app.buttons["Open Terminal"].exists, "it still sends the person to the terminal")
    XCTAssertEqual(box.value as? String, message)
    picture("f-ready")
  }

  func testALongReasonLeavesTheBoxInSightOverTheKeyboard() throws {
    try XCTSkipUnless(environment["KAGE_UI_BUSY_SHELL"] != nil, "this bench can't ask at length")
    openNotes()
    tap(newConversation)
    XCTAssertTrue(box.waitForExistence(timeout: 10), "there is nowhere to write")
    write(message)
    tap(app.buttons["Send"])
    XCTAssertTrue(app.navigationBars["claude"].waitForExistence(timeout: 40), "the Mac never lists the new tab")
    ask("claude-asks")
    XCTAssertTrue(text("Nothing was sent. Claude asks something first").waitForExistence(timeout: 90), "it waits on")
    ask("claude-asks-at-length")
    XCTAssertTrue(text("before it reads, edits or runs").waitForExistence(timeout: 30), "an old reason")
    tap(box)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "there is no keyboard")
    sleep(1)
    picture("g-keyboard-is-up")
    XCTAssertTrue(box.isHittable, "the text can't be reached")
    XCTAssertTrue(app.buttons["Send"].isHittable, "Send can't be reached")
    XCTAssertTrue(app.buttons["Open Terminal"].firstMatch.isHittable, "the terminal can't be reached")
  }

  func testATabOpenedByHandWhoseClaudeAsksFirstSaysWhyWithoutAPlaceToWrite() throws {
    tapInList(asksFirst)
    XCTAssertTrue(text("Claude asks something first").waitForExistence(timeout: 60), "the question isn't told")
    XCTAssertTrue(app.buttons["Open Terminal"].firstMatch.waitForExistence(timeout: 10))
    XCTAssertEqual(app.buttons.matching(identifier: "Open Terminal").count, 1)
    XCTAssertFalse(box.exists, "there is a place to write to a Claude that asks")
    sleep(1)
    picture("a-opened-by-hand-asks-first")
  }

  override func tearDown() async throws {
    if (testRun?.totalFailureCount ?? 0) > 0 { picture("failed") }
  }

  private var newConversation: XCUIElement { app.buttons["New Conversation in notes"].firstMatch }
  private var asksFirst: XCUIElement { app.staticTexts["asks first"].firstMatch }
  private var box: XCUIElement { app.textViews["Message"].firstMatch }

  private func text(_ part: String) -> XCUIElement {
    let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)
    return app.descendants(matching: .any).matching(says).firstMatch
  }

  private func openNotes() {
    for name in ["All Projects", "notes"] {
      tapInList(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch)
    }
  }

  private func showsOneWayToTheTerminal(gone reason: String) {
    XCTAssertTrue(text(reason).waitForNonExistence(timeout: 10), "it still says: \(reason)")
    XCTAssertEqual(app.buttons.matching(identifier: "Open Terminal").count, 1)
    XCTAssertEqual(box.value as? String, message)
  }

  private func scrollCard(to part: XCUIElement) {
    let card = app.scrollViews.containing(.button, identifier: "Send to Claude").firstMatch
    let isWhole = {
      part.exists && part.isHittable && part.frame.minY >= card.frame.minY - 1
        && part.frame.minY + min(part.frame.height, card.frame.height) <= card.frame.maxY + 1
    }
    for _ in 0..<24 where !isWhole() {
      let low = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
      let high = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
      low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .default, thenHoldForDuration: 0.1)
    }
    XCTAssertTrue(isWhole(), "\(part.frame) is cut by the card's edge, \(card.frame)")
  }

  private func write(_ text: String) {
    tap(box)
    box.typeText(text)
  }

  private func tapInList(_ row: XCUIElement) {
    for _ in 0..<6 where !(row.waitForExistence(timeout: 5) && row.isHittable) { app.swipeUp() }
    tap(row)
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
