import XCTest

/// A new conversation from the first screen, run by new-taps.sh in the contract folder.
@MainActor
final class SessionListNewUITests: SessionListTestCase {
  func testANewConversationInAQuietProjectTakesThreeTaps() {
    choose("ghostty")
    tap(app.buttons["New Conversation in main"].firstMatch)
    XCTAssertTrue(
      app.staticTexts.matching(startsWith("Claude starts here on Mac Studio")).firstMatch.waitForExistence(timeout: 10),
      "three taps didn't open a new conversation")
  }

  func testAProjectIsChosenAfterAndBesideAnOpenSession() {
    open(working)
    XCTAssertTrue(isOpen(working))
    back()
    choose("ghostty")
    XCTAssertTrue(app.buttons["New Conversation in main"].firstMatch.waitForExistence(timeout: 10))
    if isPad { XCTAssertTrue(isOpen(working), "it closed beside the project's page") }
  }

  func testASearchFindsAQuietProjectAndTheOpenSessionStays() {
    open(working)
    XCTAssertTrue(isOpen(working))
    back()
    let field = app.searchFields.firstMatch
    XCTAssertTrue(isInSight(field), "the first screen has no search")
    field.tap()
    app.typeText("ghost")
    XCTAssertEqual(field.value as? String, "ghost", "a key pressed right after the tap is missing")
    if isPad { XCTAssertTrue(isOpen(working), "it closed while somebody searched") }
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Cancel"].waitForNonExistence(timeout: 5), "Cancel didn't end the search")
    XCTAssertTrue(isInSight(field), "the search didn't go back into the list")
    field.tap()
    app.typeText("ghost")
    open("ghostty")
    XCTAssertTrue(app.navigationBars["ghostty"].waitForExistence(timeout: 10), "the result didn't open its project")
    XCTAssertTrue(app.buttons["New Conversation in main"].firstMatch.waitForExistence(timeout: 10))
    if isPad { XCTAssertTrue(isOpen(working), "it closed beside the project's page") }
  }

  /// Pulls the list down until it is at its top.
  private func isInSight(_ field: XCUIElement) -> Bool {
    for _ in 0..<4 where !(field.exists && field.isHittable) {
      let side = isPad ? 0.15 : 0.5
      app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.35))
        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.8)))
      sleep(1)
    }
    return field.exists && field.isHittable
  }

  private func choose(_ project: String) {
    let plus = app.buttons["New Conversation"].firstMatch
    XCTAssertTrue(waitUntil(20) { plus.exists && plus.isHittable }, "the first screen has no way to a new conversation")
    plus.tap()
    XCTAssertTrue(app.navigationBars["New Conversation"].waitForExistence(timeout: 10), "the page didn't open")
    open(project)
  }
}
