import XCTest

/// Pictures of rows with subagents. Only subagents-pictures.sh in the contract folder runs it.
@MainActor
final class SubagentsPictures: SessionListTestCase {
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    try XCTSkipIf(environment["KAGE_UI_PICTURES"] == nil, "only subagents-pictures.sh runs this")
    try await super.setUp()
  }

  func testNeedsYou() {
    picture("1-start")
    show("Fix the total when a coupon expires while the customer is paying", "2 subagents", as: "2-needs-you")
  }

  func testMoreThanThree() { show("Small screens", "5 subagents", as: "3-more-than-three") }

  func testThreeAndABranchThatIsCut() {
    show("Why do gates stay for two hours", "3 subagents", as: "4-three")
  }

  func testANameAtTheLimit() { show("Review the navigation change", "1 subagent", as: "5-a-name-at-the-limit") }

  func testACountWithoutNames() {
    XCTAssertTrue(bring(app.staticTexts[working].firstMatch), "\(working) isn't listed")
    picture("6-count-without-names")
  }

  func testAProjectsPage() {
    open("storefront-web, show all ")
    let title = app.staticTexts["Small screens"].firstMatch
    XCTAssertTrue(bring(title), "the page doesn't list the session")
    show("Small screens", "5 subagents", as: "7-page")
  }

  func testTheOpenSessionsOwnRow() throws {
    try XCTSkipUnless(isPad, "an iPhone shows the session in place of the list")
    let title = app.cells.staticTexts["Small screens"].firstMatch
    XCTAssertTrue(bring(title))
    title.tap()
    XCTAssertTrue(isOpen("Small screens"))
    show("Small screens", "5 subagents", as: "8-open-session")
  }

  private func show(_ title: String, _ count: String, as name: String) {
    XCTAssertTrue(bring(app.cells.staticTexts[title].firstMatch), "\(title) isn't listed")
    let count = app.cells.containing(.staticText, identifier: title).buttons[count].firstMatch
    XCTAssertTrue(bring(count), "\(title) doesn't say \(count)")
    picture("\(name)-closed")
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: count.frame.midX, dy: count.frame.midY)).tap()
    sleep(1)
    picture("\(name)-open")
    guard app.frame.height - app.cells.containing(.staticText, identifier: title).firstMatch.frame.maxY < 60 else {
      return
    }
    app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.15 : 0.5, dy: 0.7))
      .press(
        forDuration: 0.05,
        thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.15 : 0.5, dy: 0.3)))
    sleep(1)
    picture("\(name)-open-end")
  }

  private func picture(_ name: String) {
    sleep(1)
    guard let folder = environment["KAGE_UI_SHOTS"], let look = environment["KAGE_UI_LOOK"] else { return }
    let device = isPad ? "iPad" : app.frame.width < 380 ? "iPhone-375" : "iPhone"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(look)-\(name).png")
    do {
      try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    } catch {
      XCTFail("\(url.path): \(error)")
    }
  }
}
