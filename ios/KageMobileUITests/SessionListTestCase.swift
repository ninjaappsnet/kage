import XCTest

/// The real app with real taps, paired with the made-up Macs that list-drive.sh in the contract folder sets up. A test
/// changes a Mac by writing the snapshot its Kage gives.
@MainActor
class SessionListTestCase: XCTestCase {
  let app = XCUIApplication()
  let waiting = "Show a plan as a card and send it back with a reason"
  let working = "Rethink the projects list on the phone"
  var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
  private var before: [String: Data] = [:]

  override func setUp() async throws {
    continueAfterFailure = false
    let macs = try pairedMacs()
    for mac in macs { before[mac] = try Data(contentsOf: snapshot(of: mac)) }
    if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
    let asked = macs.map(questions)
    app.launch()
    _ = waitUntil(90) { zip(macs.map(self.questions), asked).allSatisfy { $0 > $1 } }
    _ = app.navigationBars["Sessions"].waitForExistence(timeout: 30)
    sleep(3)
  }

  override func tearDown() async throws {
    for (mac, content) in before { try content.write(to: snapshot(of: mac), options: .atomic) }
    try? FileManager.default.removeItem(at: failNewTab)
  }
}

extension SessionListTestCase {
  private var bench: URL {
    URL(fileURLWithPath: ProcessInfo.processInfo.environment["KAGE_UI_BENCH"] ?? "/nonexistent")
  }
  var failNewTab: URL { bench.appendingPathComponent("studio/fail-new-tab") }

  private func pairedMacs() throws -> [String] {
    let folders = try FileManager.default.contentsOfDirectory(at: bench, includingPropertiesForKeys: nil)
    let macs = folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("port").path) }
    return try XCTUnwrap(macs.isEmpty ? nil : macs.map(\.lastPathComponent).sorted(), "no Macs in \(bench.path)")
  }

  /// Asks list-drive.sh to end a Mac's sshd ("lose"), to have it refuse this device ("refuse"), or to undo both
  /// ("back").
  func tell(_ mac: String, _ what: String) throws {
    let file = bench.appendingPathComponent("\(mac)/\(what)")
    try Data().write(to: file)
    XCTAssertTrue(waitUntil(20) { !FileManager.default.fileExists(atPath: file.path) }, "\(mac) didn't \(what)")
  }

  func snapshot(of mac: String) -> URL { bench.appendingPathComponent("\(mac)/snapshot.json") }

  func questions(to mac: String) -> Int {
    let log = try? String(contentsOf: bench.appendingPathComponent("\(mac)/queries.ndjson"), encoding: .utf8)
    return log?.split(separator: "\n").count ?? 0
  }

  func change(_ mac: String, _ change: (inout [[String: Any]]) -> Void) throws {
    let content = try JSONSerialization.jsonObject(with: Data(contentsOf: snapshot(of: mac)))
    var whole = try XCTUnwrap(content as? [String: Any])
    var projects = try XCTUnwrap(whole["repositories"] as? [[String: Any]])
    change(&projects)
    whole["repositories"] = projects
    try JSONSerialization.data(withJSONObject: whole).write(to: snapshot(of: mac), options: .atomic)
  }

  func withAgents(_ agents: [[String: Any]], _ title: String, in project: [String: Any]) -> [String: Any] {
    var project = project
    project["worktrees"] = (project["worktrees"] as? [[String: Any]])?.map { worktree in
      var worktree = worktree
      worktree["tabs"] = (worktree["tabs"] as? [[String: Any]])?.map { tab in
        tab["title"] as? String == title ? tab.merging(["agents": agents]) { $1 } : tab
      }
      return worktree
    }
    return project
  }

  func startsWith(_ text: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", text) }

  func isOpen(_ title: String) -> Bool { app.navigationBars[title].waitForExistence(timeout: 10) }

  func openKage() {
    open("kage, show all 9 worktrees")
    XCTAssertTrue(app.navigationBars["kage"].waitForExistence(timeout: 5), "the project's page didn't open")
  }

  /// Scrolls to the button or row and taps it.
  func open(_ start: String) {
    let button = app.buttons.matching(startsWith(start)).firstMatch
    let element =
      button.exists || !app.staticTexts[start].firstMatch.exists ? button : app.staticTexts[start].firstMatch
    XCTAssertTrue(reach(element), "\(start) can't be reached")
    element.tap()
    sleep(1)
  }

  func reach(_ element: XCUIElement) -> Bool {
    let top: CGFloat = isPad ? 76 : 120
    let bottom = app.frame.height - 60
    let side = isPad ? 0.15 : 0.5
    for _ in 0..<40 {
      let frame = (try? element.snapshot())?.frame ?? .zero
      if !frame.isEmpty, frame.minY > top, frame.maxY < bottom, element.isHittable { return true }
      let isAbove = !frame.isEmpty && frame.minY <= top
      app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: isAbove ? 0.45 : 0.6))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: isAbove ? 0.6 : 0.4)))
    }
    return false
  }

  func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitUntil(20) { element.exists && element.isHittable }, "\(element) never became tappable")
    element.tap()
  }

  func tapClose() {
    let close = app.buttons["Close Tab"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 5), "Close Tab isn't offered")
    sleep(1)
    close.tap()
  }

  func back() {
    guard !isPad else { return }
    app.navigationBars.buttons.firstMatch.tap()
    sleep(1)
  }

  func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if condition() { return true }
      usleep(300_000)
    }
    return condition()
  }
}

extension XCUIApplication {
  /// The first heading of the list below a Mac's name. It is there once the Mac has answered, at every text size.
  var firstHeading: XCUIElement {
    descendants(matching: .any).matching(NSPredicate(format: "label == 'Needs You' OR label CONTAINS ', show '"))
      .firstMatch
  }

  /// The way to a tab without an agent, which the first screen doesn't list.
  func openPage(of project: String) {
    XCTAssertTrue(collectionViews.firstMatch.waitForExistence(timeout: 90), "the list never came")
    for name in ["All Projects", project] {
      tapInList(buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch)
    }
  }

  func tapInList(_ row: XCUIElement) {
    XCTAssertTrue(scrolls(to: row), "\(row) can't be reached")
    row.tap()
  }

  /// A row below the screen isn't in the list's accessibility tree until the list is scrolled to it.
  func scrolls(to row: XCUIElement, _ velocity: XCUIGestureVelocity = .default) -> Bool {
    for _ in 0..<12 {
      if row.waitForExistence(timeout: 8), row.isHittable { return true }
      collectionViews.firstMatch.swipeUp(velocity: velocity)
    }
    return row.exists && row.isHittable
  }
}
