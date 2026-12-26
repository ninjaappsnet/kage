import XCTest

/// The state word of a session with subagents at the largest text, where it stands right above their count. Run by
/// state-word.sh in the contract folder.
@MainActor
final class SubagentsLargestTextUITests: SessionListTestCase {
  func testATapOnTheStateWordOpensTheSessionAndNoNames() throws {
    let row = app.cells.containing(.staticText, identifier: "Small screens").firstMatch
    let branch = row.staticTexts["feat/new-navigation"].firstMatch
    let count = row.buttons["5 subagents"].firstMatch
    XCTAssertTrue(bring(branch), "the row can't be reached")
    let word = placeOfTheStateWord(between: branch.frame, and: count.frame)
    print("STATE WORD \(isPad ? "ipad" : "iphone"): \(word), the count: \(count.frame), the branch: \(branch.frame)")
    XCTAssertGreaterThan(word.height, 40, "no line stands between the branch and the count")
    XCTAssertLessThan(word.midY, app.frame.height - 60)
    try picture("before")

    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: word.midX, dy: word.midY)).tap()
    let isShown = waitUntil(10) { self.app.navigationBars["Small screens"].exists }
    try picture("after")
    XCTAssertTrue(isShown, "a tap on the state word opens no session")
    back()
    XCTAssertTrue(count.waitForExistence(timeout: 5))
    XCTAssertFalse(row.staticTexts["Check the menu at every width"].exists, "a tap on the state word opened the names")
  }

  /// The word is hidden from accessibility, so its place is what its neighbours leave free, as wide as in its font.
  private func placeOfTheStateWord(between branch: CGRect, and count: CGRect) -> CGRect {
    let width = ("Working" as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline)])
      .width
    return CGRect(x: branch.minX, y: branch.maxY, width: width, height: count.minY - branch.maxY)
  }

  private func picture(_ name: String) throws {
    sleep(1)
    guard let folder = ProcessInfo.processInfo.environment["KAGE_UI_SHOTS"] else { return }
    let file = URL(fileURLWithPath: folder).appendingPathComponent("\(isPad ? "iPad" : "iPhone")-\(name).png")
    try XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
  }
}
