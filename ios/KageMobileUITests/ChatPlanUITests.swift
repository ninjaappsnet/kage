import XCTest

/// Reads made-up plans of Claude and sends them back with real taps, on the bench of plan-card-shots.sh in the contract
/// folder.
final class ChatPlanUITests: PlanCardTestCase {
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
}
