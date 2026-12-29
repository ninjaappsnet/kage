import XCTest

/// Reads made-up plans of Claude to their end and approves them with real taps, on the bench of plan-approve-shots.sh
/// in the contract folder. An approval only ever reaches that bench: every tap on the button first looks that the
/// bench's Mac has a home and a socket of its own, and then that the answer landed there.
final class ChatPlanApproveUITests: PlanCardTestCase {
  private static let place = "The button to approve stands below the plan's last line."

  func testTheThreeModes() throws {
    for (tab, mode) in [("always ask", "Always Ask"), ("file changes", "File Changes"), ("auto mode", "Auto Mode")] {
      openPlan(tab)
      if tab == "auto mode" { picture("1-before-it-is-read") }
      readToTheEnd(mode)
      picture("2-\(tab.replacing(" ", with: "-"))")
    }
    turns("2-auto-mode-on-its-side") { reach(approve("Auto Mode")) }
  }

  func testApproving() throws {
    openPlan("approved")
    readToTheEnd("Auto Mode")
    try approves("approved", "Auto Mode", told: "auto")
    XCTAssertTrue(waitUntil(30) { self.app.buttons["Done"].exists }, "the card didn't close")
    XCTAssertTrue(text("Sent").exists, "nothing says that it was sent")
    sleep(3)
    picture("3-sent")
    tap(app.buttons["Done"])
  }

  func testWordsStandInTheField() throws {
    openPlan("words first")
    write(mine)
    picture("4-words-and-the-keyboard")
    open("words first")
    reach(approve("Auto Mode"))
    XCTAssertFalse(approve("Auto Mode").isEnabled, "it can be approved beside words")
    reach(text("Your words go with Send Back. Clear them to approve the plan."))
    picture("4-words")
    hidesTheKeyboard()
    turns("4-words-on-its-side") { reach(approve("Auto Mode")) }
  }

  func testTheModeIsChangedOnTheMac() throws {
    openPlan("another mode")
    readToTheEnd("Auto Mode")
    try lists("another mode", mode: "acceptEdits")
    XCTAssertTrue(approve("File Changes").waitForExistence(timeout: 30), "the button names the old mode")
    reach(approve("File Changes"))
    if !waitUntil(3, { self.approve("File Changes").isEnabled }) {
      picture("5-new-lines-not-shown-yet")
      reach(text("The mode was changed on the Mac."))
      reach(approve("File Changes"))
    }
    XCTAssertTrue(waitUntil(10) { self.approve("File Changes").isEnabled }, "it never comes on")
    picture("5-another-mode")
    try replies("another mode", ["reply": "otherMode", "list": try list("another mode", mode: "default")])
    try approves("another mode", "File Changes", told: "acceptEdits")
    XCTAssertTrue(approve("Always Ask").waitForExistence(timeout: 30), "the button names the old mode")
    let refused = text("Nothing was approved: the mode was changed on the Mac.")
    XCTAssertTrue(refused.waitForExistence(timeout: 10), "nothing says what became of it")
    reach(refused)
    picture("5-refused")
  }

  func testThePlanWasChanged() throws {
    openPlan("the plan changed")
    readToTheEnd("Auto Mode")
    let waiting = ["kind": "permission", "words": "approve plan"]
    try replies("the plan changed", ["reply": "changed", "list": ["requests": [], "waiting": waiting]])
    try approves("the plan changed", "Auto Mode", told: "auto")
    XCTAssertTrue(waitUntil(30) { self.app.buttons["Done"].exists }, "the card didn't close")
    sleep(2)
    picture("6-the-plan-changed")
  }

  func testAVersionThatWasNotTried() throws {
    openPlan("not tried")
    let reason = text("Kage wasn't tried with Claude Code 2.1.360 for this.")
    XCTAssertTrue(reason.waitForExistence(timeout: 10), "the reason isn't there")
    reach(text("The app's settings stay as they are."))
    XCTAssertFalse(anyApproval.exists, "there is a button")
    picture("7-not-tried")
    turns("7-not-tried-on-its-side") {
      let said = NSPredicate(format: "label CONTAINS %@", "Kage wasn't tried with Claude Code 2.1.360 for this.")
      let places = app.staticTexts.matching(said)
      let isPad = UIDevice.current.userInterfaceIdiom == .pad
      XCTAssertGreaterThanOrEqual(places.count, isPad ? 1 : 2, "a phone on its side says it above and below the plan")
      if places.count > 1 { reach(places.element(boundBy: 1)) }
    }
  }

  /// Nothing was approved, and the plan stays until Claude's prompt goes.
  func testNothingWasApproved() throws {
    for (tab, reply, says) in [
      ("refused", "refused", "Nothing was approved."), ("another first", "other", "Another answer was sent first"),
    ] {
      openPlan(tab)
      readToTheEnd("Auto Mode")
      try replies(tab, ["reply": reply])
      try approves(tab, "Auto Mode", told: "auto")
      XCTAssertTrue(text(says).waitForExistence(timeout: 30), "nothing says what became of it")
      reach(text(says))
      picture("10-\(reply)")
      closes(tab)
      picture("10-\(reply)-closed")
      tap(app.buttons["Done"])
    }
  }

  func testNobodyKnowsAndTheCardCloses() throws {
    openPlan("in doubt")
    readToTheEnd("Auto Mode")
    try replies("in doubt", ["reply": NSNull()])
    try approves("in doubt", "Auto Mode", told: "auto")
    XCTAssertTrue(app.buttons["Send Again"].waitForExistence(timeout: 40), "it is never in doubt")
    closes("in doubt")
    let says = text("It isn't known whether the approval arrived. Check the terminal.")
    XCTAssertTrue(says.exists, "the card doesn't say that nobody knows")
    picture("11-in-doubt-closed")
    turns("11-in-doubt-closed-on-its-side") {
      XCTAssertTrue(says.isHittable && app.buttons["Done"].isHittable, "it isn't in sight")
    }
  }

  /// The tap is on its way, and then nobody knows what became of it.
  func testNoAnswerOnItsSide() throws {
    openPlan("no answer")
    try turns(nil) {
      readToTheEnd("Auto Mode")
      try replies("no answer", ["pause": 8, "reply": NSNull()])
      try approves("no answer", "Auto Mode", told: nil)
      sleep(1)
      picture("8-on-its-side-on-its-way")
      let again = app.buttons["Send Again"]
      XCTAssertTrue(again.waitForExistence(timeout: 40), "it is never in doubt")
      picture("8-on-its-side-in-doubt")
      reach(again)
      picture("8-on-its-side-send-again")
    }
    picture("8-send-again")
  }

  func testALongPlanIsNotReadAtOnce() throws {
    openPlan("long plan")
    XCTAssertTrue(text(Self.place).exists, "nothing says where the button is")
    XCTAssertFalse(approve("Auto Mode").isEnabled, "it can be approved at its first line")
    picture("9-long-plan")
    turns("9-long-plan-on-its-side") {}
    turns("9-long-plan-on-its-side-in-the-middle") { for _ in 0..<2 { flick() } }
  }
}

extension ChatPlanApproveUITests {
  private var anyApproval: XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Approve ·'")).firstMatch
  }

  private func approve(_ mode: String) -> XCUIElement { app.buttons["Approve · \(mode)"] }

  private func readToTheEnd(_ mode: String) {
    reach(approve(mode))
    XCTAssertTrue(waitUntil(20) { self.approve(mode).isEnabled }, "it can't be approved after it was read")
  }

  /// Slowly, so that every line is seen. The largest text on the smallest phone needs more than 40 drags, and an iPad
  /// takes a short one for a tap.
  private func reach(_ element: XCUIElement) {
    var (last, extra) = (CGRect.null, CGFloat.zero)
    for _ in 0..<80 {
      let place = card.frame
      let frame = element.exists ? element.frame : .null
      extra = !frame.isNull && frame == last ? extra + 6 : 0
      last = frame
      let isTall = frame.height > place.height && frame.minY < place.maxY - 20
      if !frame.isNull, frame.minY >= place.minY - 1, frame.maxY <= place.maxY + 1 || isTall { return }
      let isAbove = !frame.isNull && frame.minY < place.minY
      let missing = frame.isNull ? .infinity : isAbove ? place.minY - frame.minY : frame.maxY - place.maxY
      let way = min(place.height * 0.5, max(missing + 4, 14) + extra)
      let corner = app.coordinate(withNormalizedOffset: .zero)
      let high = corner.withOffset(CGVector(dx: place.midX, dy: place.midY - way / 2))
      let low = corner.withOffset(CGVector(dx: place.midX, dy: place.midY + way / 2))
      let (start, end) = isAbove ? (high, low) : (low, high)
      start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }
    XCTFail("\(element) can't be reached")
  }

  /// An iPad keeps it when another session is opened, and on its side it leaves no room for the button.
  private func hidesTheKeyboard() {
    let hide = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'hide keyboard'")).firstMatch
    guard hide.exists else { return }
    tap(hide)
    XCTAssertTrue(waitUntil(10) { !self.app.keyboards.firstMatch.exists }, "the keyboard stays")
  }

  private func turns(_ name: String?, _ look: () throws -> Void) rethrows {
    turn(to: .landscapeLeft)
    defer { turn(to: .portrait) }
    try look()
    if let name { picture(name) }
  }
}

/// What the script's fake Kage says, by the files it reads.
extension ChatPlanApproveUITests {
  private var bench: URL { URL(fileURLWithPath: environment["KAGE_UI_BENCH"] ?? "/nonexistent") }

  private var answers: [String] {
    let written = try? String(contentsOf: bench.appendingPathComponent("answers.ndjson"), encoding: .utf8)
    return written?.split(separator: "\n").map(String.init) ?? []
  }

  private func approves(_ tab: String, _ mode: String, told: String?) throws {
    let folder = bench.path
    XCTAssertTrue(folder.contains("/kgd-"), "\(folder) isn't a bench")
    let server = try String(contentsOf: bench.appendingPathComponent("sshd_config"), encoding: .utf8)
    for own in [
      "HOME=\(folder)/h ", "SUPACODE_SOCKET_PATH=\(folder)/pid-1 ", "KAGE_SOCKET_DIRECTORY=\(folder)/sockets ",
    ] {
      XCTAssertTrue(server.contains(own), "the Mac isn't the bench's own: \(own)")
    }
    let before = answers.count
    tap(approve(mode))
    let landed = waitUntil(30) { self.answers.count == before + 1 }
    XCTAssertTrue(landed, "the answer didn't land on the bench, \(card.debugDescription)")
    let answer = try XCTUnwrap(answers.last)
    XCTAssertTrue(answer.contains(try surface(tab)), "it answered another tab: \(answer)")
    if let told { XCTAssertTrue(answer.contains("\"mode\": \"\(told)\""), "it approved another mode: \(answer)") }
  }

  private func surface(_ tab: String) throws -> String {
    let name = "tabs/\(tab.replacing(" ", with: "-")).json"
    let listed = try JSONSerialization.jsonObject(with: Data(contentsOf: bench.appendingPathComponent(name)))
    return try XCTUnwrap((listed as? [String: Any])?["surfaceID"] as? String)
  }

  private func requests(_ tab: String, _ ending: String = "json") throws -> URL {
    bench.appendingPathComponent("requests/\(try surface(tab)).\(ending)")
  }

  private func list(_ tab: String, mode: String) throws -> [String: Any] {
    let listed = try JSONSerialization.jsonObject(with: Data(contentsOf: requests(tab)))
    var request = try XCTUnwrap(((listed as? [String: Any])?["requests"] as? [[String: Any]])?.first)
    var plan = try XCTUnwrap(request["plan"] as? [String: Any])
    plan["approval"] = ["mode": mode]
    request["plan"] = plan
    return ["requests": [request]]
  }

  private func lists(_ tab: String, mode: String) throws {
    try JSONSerialization.data(withJSONObject: list(tab, mode: mode)).write(to: requests(tab), options: .atomic)
  }

  private func closes(_ tab: String) {
    ask("close-\(tab.replacing(" ", with: "-"))")
    XCTAssertTrue(waitUntil(30) { self.app.buttons["Done"].exists }, "the card didn't close")
    sleep(2)
  }

  private func replies(_ tab: String, _ told: [String: Any]) throws {
    try JSONSerialization.data(withJSONObject: told).write(to: requests(tab, "reply"), options: .atomic)
  }
}
