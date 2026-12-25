import XCTest

/// Pictures of "+" and the search over made-up Macs. Only search-pictures.sh in the contract folder runs it.
@MainActor
final class SessionListSearchPictures: SessionListTestCase {
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    try XCTSkipIf(environment["KAGE_UI_PICTURES"] == nil, "only search-pictures.sh runs this")
    try await super.setUp()
  }

  func testPictures() throws {
    let folder = URL(fileURLWithPath: try XCTUnwrap(environment["KAGE_UI_SHOTS"]))
    let look = try XCTUnwrap(environment["KAGE_UI_LOOK"])
    func picture(_ name: String) throws {
      sleep(2)
      try XCUIScreen.main.screenshot().pngRepresentation
        .write(to: folder.appendingPathComponent("\(isPad ? "iPad" : "iPhone")-\(look)-\(name).png"))
    }
    if isPad, look == "largest" {
      top()
      app.searchFields.firstMatch.tap()
      app.typeText("rethink")
      sleep(1)
      app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rethink'")).firstMatch.tap()
      XCTAssertTrue(isOpen(working), "the result didn't open")
    } else if isPad {
      open(working)
    }
    top()
    try picture("1-first")
    app.buttons["New Conversation"].firstMatch.tap()
    try picture("2-choose")
    app.navigationBars.buttons.firstMatch.tap()
    sleep(1)
    top()
    let field = app.searchFields.firstMatch
    field.tap()
    try picture("3-search-begun")
    app.typeText("re")
    try picture("4-results-keyboard")
    let side = isPad ? 0.15 : 0.5
    app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.45))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.98)))
    try picture("5-results-top")
    app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.6))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.35)))
    try picture("6-results-scrolled")
    field.tap()
    app.typeText("xyz")
    try picture("7-nothing-keyboard")
    app.buttons["Cancel"].firstMatch.tap()
    try picture("8-after-cancel")
  }

  private func top() {
    let side = isPad ? 0.15 : 0.5
    for _ in 0..<5 where !app.searchFields.firstMatch.isHittable {
      app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.35))
        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.85)))
    }
    sleep(1)
  }
}
