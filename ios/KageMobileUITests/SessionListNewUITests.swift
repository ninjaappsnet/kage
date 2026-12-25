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

  private func choose(_ project: String) {
    let plus = app.buttons["New Conversation"].firstMatch
    XCTAssertTrue(waitUntil(20) { plus.exists && plus.isHittable }, "the first screen has no way to a new conversation")
    plus.tap()
    XCTAssertTrue(app.navigationBars["New Conversation"].waitForExistence(timeout: 10), "the page didn't open")
    open(project)
  }
}
