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
    turns("4-words-on-its-side") {
      if UIDevice.current.userInterfaceIdiom == .pad { tap(field) }
      says("the button is \(approve("Auto Mode").frame), its card \(card.frame)")
      hidesTheKeyboard()
      reach(approve("Auto Mode"))
    }
    closes("words first")
    claudeGoesOn()
    turns("12-words-kept-copied-on-its-side") {
      picture("12-words-kept-on-its-side")
      tap(app.buttons["Copy"])
      XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5), "nothing says that they were copied")
    }
  }

  /// What became of the words gets less and less room.
  func testAClosedCardOverTheKeyboardAndALongDraft() throws {
    openPlan("closed draft")
    write(mine)
    hidesTheKeyboard()
    closes("closed draft")
    turns("14-closed-on-its-side") {}
    picture("14-closed")
    let box = app.textViews["Message"].firstMatch
    tap(box)
    if !waitUntil(3, { self.isKeyboardUp }) { tap(box) }
    XCTAssertTrue(waitUntil(10) { self.isKeyboardUp }, "the keyboard didn't come")
    picture("14-closed-and-the-keyboard")
    turns("14-closed-and-the-keyboard-on-its-side") {}
    box.typeText(String(repeating: "Leave the second step out. ", count: 12))
    picture("14-closed-and-a-long-draft")
    turns("14-closed-and-a-long-draft-on-its-side") {}
    turns("14-closed-and-the-keyboard-hidden-on-its-side") {
      putsTheKeyboardAway()
      XCTAssertTrue(app.buttons["Done"].isHittable, "it can't be put away")
    }
  }

  func testALongDraftUnderALivePlan() throws {
    openPlan("live draft")
    let box = app.textViews["Message"].firstMatch
    tap(box)
    if !waitUntil(3, { self.isKeyboardUp }) { tap(box) }
    XCTAssertTrue(waitUntil(10) { self.isKeyboardUp }, "the keyboard didn't come")
    box.typeText(String(repeating: "Leave the second step out. ", count: 12))
    tells("upright, a long draft")
    picture("16-live-and-a-long-draft")
    turns("16-live-and-a-long-draft-on-its-side") { tells("on its side, a long draft") }
    turns("16-live-and-the-keyboard-hidden-on-its-side") {
      putsTheKeyboardAway()
      tells("on its side, a long draft, the keyboard hidden")
      XCTAssertTrue(sendBack.isHittable, "the plan's foot is away")
    }
    turns("16-live-and-the-field-typed-in-on-its-side") {
      tap(field)
      if !waitUntil(3, { self.isKeyboardUp }) { tap(field) }
      XCTAssertTrue(waitUntil(10) { self.isKeyboardUp }, "the keyboard didn't come")
      tells("on its side, the field typed in")
    }
  }

  /// A phone as wide as the Pro Max has the list of sessions beside the chat on its side, as an iPad has it.
  func testTheListComesAndGoesBesideALivePlan() throws {
    openPlan("beside list")
    tells("upright, the plan's top")
    picture("15-upright")
    if UIDevice.current.userInterfaceIdiom == .pad { try listComesAndGoes("15-upright") }
    turn(to: .landscapeLeft)
    defer { turn(to: .portrait) }
    tells("on its side, the plan's top")
    picture("15-on-its-side")
    try listComesAndGoes("15-on-its-side")
  }

  private func listComesAndGoes(_ name: String) throws {
    readToTheEnd("Auto Mode")
    tells("\(name), read")
    picture("\(name)-read")
    XCTAssertTrue(listButton.exists, "no button for the list among \(app.navigationBars.buttons.debugDescription)")
    ask("record-\(name)")
    defer { ask("stop-record") }
    for time in ["first", "second"] {
      tap(listButton)
      sleep(4)
      tells("\(name), after the \(time) tap on the list's button")
      picture("\(name)-after-the-\(time)-tap")
    }
    readToTheEnd("Auto Mode")
    tells("\(name), read again")
  }

  /// The first of two quick taps closes the list, and the second one lands where the button stands.
  func testNothingGoesOutThroughTheListPulledOverALivePlan() throws {
    openPlan("pulled list")
    turn(to: .landscapeLeft)
    defer { turn(to: .portrait) }
    hidesTheList()
    readToTheEnd("Auto Mode")
    let before = answers.count
    let button = approve("Auto Mode").frame
    guard pullsTheList() else { return tells("18, the list can't lie over the chat") }
    tells("18, the list lies over the plan")
    picture("18-the-list-over-a-live-plan")
    XCTAssertFalse(approve("Auto Mode").isEnabled, "it can be approved under the list")
    let corner = app.coordinate(withNormalizedOffset: .zero)
    corner.withOffset(CGVector(dx: button.midX, dy: button.midY)).doubleTap()
    sleep(4)
    XCTAssertEqual(answers.count, before, "an approval went out through the list")
    tells("18, after two quick taps")
    picture("18-after-two-quick-taps")
    XCTAssertTrue(waitUntil(20) { self.approve("Auto Mode").isEnabled }, "it never comes on again")
  }

  func testAPlanThatCameUnderTheListWasNotSeen() throws {
    let listed = try Data(contentsOf: requests("late plan"))
    let waiting = ["kind": "permission", "words": "approve plan"]
    try JSONSerialization.data(withJSONObject: ["requests": [], "waiting": waiting])
      .write(to: requests("late plan"), options: .atomic)
    open("late plan")
    XCTAssertTrue(app.textViews["Message"].firstMatch.waitForExistence(timeout: 90), "the chat didn't come")
    turn(to: .landscapeLeft)
    defer { turn(to: .portrait) }
    hidesTheList()
    guard pullsTheList() else { return tells("19, the list can't lie over the chat") }
    try listed.write(to: requests("late plan"), options: .atomic)
    let button = approve("Always Ask")
    XCTAssertTrue(button.waitForExistence(timeout: 30), "the plan didn't come")
    sleep(4)
    tells("19, a plan came under the list")
    picture("19-a-plan-under-the-list")
    XCTAssertFalse(button.isEnabled, "it was read under the list")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
    XCTAssertTrue(waitUntil(10) { !self.isTheListThere }, "the list stays")
    reach(button)
    XCTAssertTrue(waitUntil(20) { button.isEnabled }, "it doesn't come on without the list, so this run shows nothing")
    tells("19, the list is gone")
  }

  /// The recording shows the button while the list is held half-way.
  func testTheListHeldHalfWayOverALivePlan() throws {
    openPlan("held list")
    turn(to: .landscapeLeft)
    defer { turn(to: .portrait) }
    hidesTheList()
    readToTheEnd("Auto Mode")
    tells("20, before the pull")
    ask("record-20-the-list-held-half-way")
    defer { ask("stop-record") }
    let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
    let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: app.frame.midY))
    edge.press(forDuration: 0.05, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 2)
    sleep(3)
    tells("20, after it was let go")
    if isTheListThere { app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap() }
    XCTAssertTrue(waitUntil(20) { self.approve("Auto Mode").isEnabled }, "it never comes on again")
  }

  private var listButton: XCUIElement {
    let named = NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")
    return app.buttons.matching(named).firstMatch
  }

  /// The list begins at the screen's left edge, and the bar's title row counts as a list too.
  private var isTheListThere: Bool {
    app.collectionViews.allElementsBoundByIndex.contains {
      $0.frame.minX > -20 && $0.frame.width < app.frame.width * 0.6
    }
  }

  private func hidesTheList() {
    if isTheListThere { tap(listButton) }
    XCTAssertTrue(waitUntil(10) { !self.isTheListThere }, "the list stays")
    sleep(1)
  }

  /// Whether it lies over the chat, which keeps its place then.
  private func pullsTheList() -> Bool {
    let chat = app.textViews["Message"].firstMatch.frame
    let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
    let far = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
    edge.press(forDuration: 0.05, thenDragTo: far, withVelocity: .default, thenHoldForDuration: 0.1)
    guard waitUntil(5, { self.isTheListThere }) else { return false }
    sleep(1)
    return app.textViews["Message"].firstMatch.frame == chat
  }

  func testACommandOnItsSide() throws {
    open("a command")
    XCTAssertTrue(text("Claude asks to run this command").waitForExistence(timeout: 30), "no card")
    let allow = app.buttons["Allow Once"]
    turns("17-a-command-on-its-side") {
      for _ in 0..<10 where !(allow.isHittable && allow.isEnabled) {
        app.scrollViews.allElementsBoundByIndex.last?.swipeUp(velocity: .slow)
        sleep(2)
      }
      XCTAssertTrue(allow.isHittable && allow.isEnabled, "it can't be allowed at its end")
    }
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
    for _ in 0..<4 { flick() }
    picture("7-not-tried")
    turns("7-not-tried-on-its-side") {
      let said = NSPredicate(format: "label CONTAINS %@", "Kage wasn't tried with Claude Code 2.1.360 for this.")
      let places = app.staticTexts.matching(said)
      let isPad = UIDevice.current.userInterfaceIdiom == .pad
      XCTAssertGreaterThanOrEqual(places.count, isPad ? 1 : 2, "a phone on its side says it above and below the plan")
      for _ in 0..<4 { flick() }
    }
  }

  /// Nothing was approved, and the plan stays until Claude's prompt goes.
  func testNothingWasApproved() throws {
    try nothingWasApproved("refused", "refused", "Nothing was approved.")
    try nothingWasApproved("another first", "other", "Another answer was sent first", "-on-its-side")
  }

  private func nothingWasApproved(_ tab: String, _ reply: String, _ says: String, _ side: String = "") throws {
    openPlan(tab)
    if !side.isEmpty { turn(to: .landscapeLeft) }
    defer { turn(to: .portrait) }
    readToTheEnd("Auto Mode")
    try replies(tab, ["reply": reply])
    try approves(tab, "Auto Mode", told: "auto")
    XCTAssertTrue(text(says).waitForExistence(timeout: 30), "nothing says what became of it")
    try isBusy(tab)
    asksForASnapshot()
    sleep(2)
    picture("10-\(reply)-and-claude-works\(side)")
    reach(text(says))
    picture("10-\(reply)\(side)")
    closes(tab)
    claudeGoesOn()
    picture("10-\(reply)-closed\(side)")
    tap(app.buttons["Done"])
  }

  func testNobodyKnowsAndTheCardCloses() throws {
    openPlan("in doubt")
    try isBusy("in doubt")
    claudeGoesOn()
    turns("13-claude-works-on-its-side") {}
    readToTheEnd("Auto Mode")
    picture("13-claude-works-before-the-tap")
    try replies("in doubt", ["pause": 6, "reply": NSNull()])
    try approves("in doubt", "Auto Mode", told: nil)
    sleep(1)
    picture("13-claude-worked-before-the-tap-on-its-way")
    XCTAssertTrue(app.buttons["Send Again"].waitForExistence(timeout: 40), "it is never in doubt")
    closes("in doubt")
    let says = text("It isn't known whether the approval arrived. Check the terminal.")
    XCTAssertTrue(says.exists, "the card doesn't say that nobody knows")
    claudeGoesOn()
    picture("11-in-doubt-closed")
    turns("11-in-doubt-closed-on-its-side") {
      XCTAssertTrue(says.isHittable && app.buttons["Done"].isHittable, "it isn't in sight")
    }
  }

  /// The tap is on its way, and then nobody knows what became of it. The Mac's gate waits 5 seconds for a reply, so the
  /// snapshot that says that Claude works has to come right after the tap.
  func testNoAnswerOnItsSide() throws {
    openPlan("no answer")
    try turns(nil) {
      readToTheEnd("Auto Mode")
      try replies("no answer", ["pause": 16, "reply": NSNull()])
      asksForASnapshot()
      sleep(7)
      try isBusy("no answer")
      try approves("no answer", "Auto Mode", told: nil)
      asksForASnapshot()
      sleep(1)
      picture("8-on-its-side-on-its-way-and-claude-works")
      XCTAssertTrue(text("Sending…").exists, "the picture came too late, the answer was given up")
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
    turns("9-long-plan-on-its-side-in-the-middle") { for _ in 0..<3 { card.swipeUp(velocity: .slow) } }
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

  /// Slowly, so that every line is seen. The largest text on the smallest phone needs more than 40 drags. A drag loses
  /// its first 10 points, and a short one ends in a fling as long as half its speed.
  private func reach(_ element: XCUIElement) {
    for _ in 0..<80 {
      let place = card.frame
      let frame = element.exists ? element.frame : .null
      let isTall = frame.height > place.height && frame.minY < place.maxY - 20
      if !frame.isNull, frame.minY >= place.minY - 1, frame.maxY <= place.maxY + 1 || isTall { return }
      let isAbove = !frame.isNull && frame.minY < place.minY
      let missing = frame.isNull ? .infinity : isAbove ? place.minY - frame.minY : frame.maxY - place.maxY
      let way = min(place.height * 0.5, max(missing + 12, 14))
      let step = "drag \(isAbove ? "down" : "up") by \(way): it stands at \(frame), its card at \(place)"
      XCTContext.runActivity(named: step) { _ in }
      let corner = app.coordinate(withNormalizedOffset: .zero)
      let high = corner.withOffset(CGVector(dx: place.midX, dy: place.midY - way / 2))
      let low = corner.withOffset(CGVector(dx: place.midX, dy: place.midY + way / 2))
      let (start, end) = isAbove ? (high, low) : (low, high)
      start.press(forDuration: 0.05, thenDragTo: end, withVelocity: way < 40 ? 40 : .slow, thenHoldForDuration: 0.3)
    }
    XCTFail("\(element) can't be reached")
  }

  /// An iPad keeps it when another session is opened, and on its side it leaves no room for the button.
  private func hidesTheKeyboard() {
    let hide = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'hide keyboard'")).firstMatch
    guard isKeyboardUp, hide.exists else { return }
    tap(hide)
    XCTAssertTrue(waitUntil(10) { !self.isKeyboardUp }, "the keyboard stays")
  }

  /// A phone's keyboard has no key for it, and in a chat it goes when the terminal is shown.
  private func putsTheKeyboardAway() {
    let hide = app.buttons.matching(NSPredicate(format: "label ==[c] 'hide keyboard'")).firstMatch
    guard isKeyboardUp else { return }
    if hide.exists {
      tap(hide)
    } else {
      tap(app.buttons["Show Terminal"])
      tap(app.buttons["Show Chat"])
    }
    XCTAssertTrue(waitUntil(10) { !self.isKeyboardUp }, "the keyboard stays")
  }

  /// Where everything stands, in points, beside the pictures.
  private func tells(_ step: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let list = app.collectionViews.allElementsBoundByIndex.map { "\($0.frame)" }.joined(separator: " ")
    let button = anyApproval
    let approval = button.exists ? "\(button.frame) on \(button.isEnabled) tappable \(button.isHittable)" : "none"
    let line = """
      \(step): window \(app.frame), card \(card.frame), Send Back \(sendBack.frame) tappable \(sendBack.isHittable), \
      Approve \(approval), lists \(list), keyboard \(isKeyboardUp)

      """
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let url = URL(fileURLWithPath: folder).appendingPathComponent(
      "\(device)-places-\(environment["KAGE_UI_LOOK"] ?? "").txt")
    let before = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    try? (before + line).write(to: url, atomically: true, encoding: .utf8)
  }

  private func says(_ step: String) { XCTContext.runActivity(named: step) { _ in } }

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

  /// The phone asks every 5 seconds or more.
  private func asksForASnapshot() {
    let before = snapshots
    XCTAssertTrue(waitUntil(30) { self.snapshots > before }, "the phone asks for no snapshot")
  }

  private var snapshots: Int {
    let asked = try? String(contentsOf: bench.appendingPathComponent("q"), encoding: .utf8)
    return asked?.split(separator: "\n").count { $0.contains("host-snapshot") && $0.contains("paired-device") } ?? 0
  }

  /// Claude goes on while the approval is still on its way.
  private func isBusy(_ tab: String) throws {
    let file = bench.appendingPathComponent("tabs/\(tab.replacing(" ", with: "-")).json")
    let listed = try String(contentsOf: file, encoding: .utf8)
    XCTAssertTrue(listed.contains("\"awaitingInput\""), "it isn't waiting: \(listed)")
    try listed.replacing("\"awaitingInput\"", with: "\"busy\"").write(to: file, atomically: true, encoding: .utf8)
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

  /// The line that says so takes room from the closed card.
  private func claudeGoesOn() {
    XCTAssertTrue(text("Claude is working…").waitForExistence(timeout: 60), "nothing says that Claude goes on")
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
