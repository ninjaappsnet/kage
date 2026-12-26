import XCTest

/// The subagents in a session's row, run by subagents-taps.sh in the contract folder.
@MainActor
final class SubagentsUITests: SessionListTestCase {
  private struct Row {
    let title: String
    let branch: String
    let count: String
    let lines: Int
  }

  private struct Gesture {
    let name: String
    let offer: String
    /// Where a tap puts the offer away and does nothing else.
    let away: CGPoint
    let perform: () -> Void
  }

  private let firstName = "Check the menu at every width"
  private let without = "Look into the slow product page"
  private let rows = [
    Row(title: "Small screens", branch: "feat/new-navigation", count: "5 subagents", lines: 1),
    Row(
      title: "Why do gates stay for two hours", branch: "fix/gates-of-a-phone-that-vanished", count: "3 subagents",
      lines: 2),
  ]

  func testTheCountOpensAndClosesTheNamesAndLeavesTheSessionClosed() {
    for row in rows {
      let count = count(of: row)
      openAnother()
      let places: [(String, (CGRect, CGRect) -> CGPoint)] = [
        ("its words", { count, _ in CGPoint(x: count.midX, y: count.midY) }),
        ("the row's trailing edge", { count, cell in CGPoint(x: cell.maxX - 6, y: count.midY) }),
        ("under its words", { count, cell in CGPoint(x: count.midX, y: min(count.maxY + 8, cell.maxY - 3)) }),
      ]
      for (place, point) in places {
        tap(point(count.frame, cell(of: row).frame))
        XCTAssertTrue(names(in: row).waitForExistence(timeout: 5), "\(row.title): a tap on \(place) opens no names")
        XCTAssertFalse(isShown(row), "\(row.title): a tap on \(place) opened the session")
        tap(CGPoint(x: count.frame.midX, y: count.frame.midY))
        XCTAssertTrue(names(in: row).waitForNonExistence(timeout: 5), "\(row.title): the names stay")
        XCTAssertFalse(isShown(row), "\(row.title): closing the names opened the session")
      }
    }
  }

  func testEverythingElseInARowOfOneLineOpensTheSession() { everythingElseOpensTheSession(rows[0]) }

  func testEverythingElseInARowOfTwoLinesOpensTheSession() { everythingElseOpensTheSession(rows[1]) }

  private func everythingElseOpensTheSession(_ row: Row) {
    let count = count(of: row)
    let title = cell(of: row).staticTexts[row.title].firstMatch
    let line = title.frame.height / CGFloat(row.lines)
    XCTAssertEqual(line, 22, accuracy: 4, "\(row.title) doesn't take \(row.lines) lines: \(title.frame)")
    let branch = cell(of: row).staticTexts[row.branch].firstMatch
    let places: [(String, () -> CGPoint)] = [
      ("the title's first line", { CGPoint(x: title.frame.minX + 20, y: title.frame.minY + line / 2) }),
      ("the title's last line", { CGPoint(x: title.frame.minX + 20, y: title.frame.maxY - 4) }),
      ("the title's end", { CGPoint(x: title.frame.maxX - 4, y: title.frame.maxY - 4) }),
      ("above the count", { CGPoint(x: count.frame.midX, y: title.frame.maxY - 4) }),
      ("the state word", { CGPoint(x: self.cell(of: row).frame.maxX - 44, y: title.frame.minY + line / 2) }),
      ("the mark", { CGPoint(x: title.frame.minX - 28, y: title.frame.minY + line / 2) }),
      ("the branch", { CGPoint(x: branch.frame.midX, y: branch.frame.midY) }),
    ]
    for (place, point) in places {
      openAnother()
      XCTAssertTrue(bring(count))
      tap(point())
      XCTAssertTrue(waitUntil(10) { self.isShown(row) }, "\(row.title): a tap on \(place) opens no session")
      back()
      XCTAssertFalse(names(in: row).exists, "\(row.title): a tap on \(place) opened the names")
    }
  }

  func testTheMarkAndTheTitleStayWhereTheyAreOnTheFirstScreen() {
    for row in rows { theMarkAndTheTitleStay(in: row) }
  }

  func testTheMarkAndTheTitleStayWhereTheyAreOnThePage() {
    open("storefront-web, show all ")
    theMarkAndTheTitleStay(in: rows[0])
  }

  private func theMarkAndTheTitleStay(in row: Row) {
    _ = count(of: row)
    let mark = cell(of: row).images["Working"].firstMatch
    let title = cell(of: row).staticTexts[row.title].firstMatch
    XCTAssertTrue(mark.exists, "\(row.title) has no mark")
    let closed = [mark.frame, title.frame]
    for isOpen in [true, false] {
      show(row, isOpen: isOpen)
      sleep(1)
      for (now, before) in zip([mark.frame, title.frame], closed) {
        XCTAssertEqual(now.minX, before.minX, accuracy: 0.5, row.title)
        XCTAssertEqual(now.midY, before.midY, accuracy: 0.5, "\(row.title), \(isOpen ? "open" : "closed again")")
      }
    }
  }

  func testATapOnANameOpensTheSession() {
    for row in rows {
      let count = count(of: row)
      let places: [(String, (CGRect, CGRect) -> CGPoint)] = [
        ("the first name", { name, _ in CGPoint(x: name.midX, y: name.midY) }),
        ("the first name's upper edge", { name, _ in CGPoint(x: name.midX, y: name.minY + 2) }),
        ("beside the first name", { name, cell in CGPoint(x: cell.maxX - 30, y: name.midY) }),
      ]
      for (place, point) in places {
        openAnother()
        XCTAssertTrue(bring(count))
        show(row, isOpen: true)
        XCTAssertTrue(bring(names(in: row)))
        tap(point(names(in: row).frame, cell(of: row).frame))
        XCTAssertTrue(waitUntil(10) { self.isShown(row) }, "\(row.title): a tap on \(place) opens no session")
        back()
        XCTAssertTrue(names(in: row).waitForExistence(timeout: 5), "\(row.title): a tap on \(place) closed the names")
      }
    }
  }

  func testSwipesAndTheMenuStartOnTheCountAndOnAnOpenName() {
    let row = rows[0]
    let count = count(of: row)
    openAnother()
    for isOpen in [false, true] {
      show(row, isOpen: isOpen)
      let place = isOpen ? names(in: row) : count
      let start = CGPoint(x: place.frame.midX, y: place.frame.midY)
      let elsewhereInTheList = CGPoint(x: start.x, y: start.y + (start.y < app.frame.midY ? 200 : -200))
      let gestures = [
        Gesture(name: "swipe to the left", offer: "Close Tab", away: elsewhereInTheList) {
          self.drag(from: start, by: -110)
        },
        Gesture(name: "swipe to the right", offer: "Project", away: elsewhereInTheList) {
          self.drag(from: start, by: 110)
        },
        Gesture(name: "long press", offer: "Close Tab", away: CGPoint(x: start.x, y: 100)) {
          self.at(start).press(forDuration: 1.2)
        },
      ]
      for gesture in gestures {
        let state = "\(gesture.name) on \(isOpen ? "a name" : "the count")"
        let offer = app.buttons[gesture.offer].firstMatch
        XCTAssertFalse(offer.exists, "\(state): \(gesture.offer) is there before")
        gesture.perform()
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "\(state) offers no \(gesture.offer)")
        at(gesture.away).tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5), "\(state): \(gesture.offer) stays")
        XCTAssertFalse(isShown(row), "\(state) opened the session")
        XCTAssertEqual(names(in: row).exists, isOpen, "\(state) toggled the names")
      }
    }
  }

  func testAPointersClickGoesWhereATapGoes() throws {
    try XCTSkipUnless(XCUIDevice.shared.supportsPointerInteraction, "this device has no pointer")
    let row = rows[0]
    let count = count(of: row)
    openAnother()
    at(CGPoint(x: count.frame.midX, y: count.frame.midY)).click()
    XCTAssertTrue(names(in: row).waitForExistence(timeout: 5), "a click on the count opens no names")
    XCTAssertFalse(isShown(row), "a click on the count opened the session")
    let name = names(in: row).frame
    at(CGPoint(x: name.midX, y: name.midY)).click()
    XCTAssertTrue(waitUntil(10) { self.isShown(row) }, "a click on a name opens no session")
  }

  func testTheCountsTargetInARowOfOneLine() { theCountsTargetIsHighEnough(in: rows[0]) }

  func testTheCountsTargetInARowOfTwoLines() { theCountsTargetIsHighEnough(in: rows[1]) }

  private func theCountsTargetIsHighEnough(in row: Row) {
    let count = count(of: row)
    for isOpen in [false, true] {
      let state = "\(row.title), \(isOpen ? "open" : "closed")"
      openAnother()
      show(row, isOpen: isOpen)
      let top = count.frame.minY
      let end = isOpen ? names(in: row).frame.minY : cell(of: row).frame.maxY
      let toggles = { (spot: CGFloat) in
        self.openAnother()
        self.show(row, isOpen: isOpen)
        self.tap(CGPoint(x: count.frame.midX, y: spot))
        if self.waitUntil(1.5, { self.isShown(row) }) {
          self.back()
          return false
        }
        return self.names(in: row).exists != isOpen
      }
      guard let first = stride(from: top - 4, to: end, by: 0.5).first(where: toggles),
        let last = stride(from: isOpen ? end + 1 : end - 0.5, to: first, by: -0.5).first(where: toggles)
      else { return XCTFail("\(state): nothing in the band toggles") }
      print("TARGET \(isPad ? "ipad" : "iphone") \(state): \(last - first) of \(end - top + 2) from \(first - top)")
      XCTAssertGreaterThanOrEqual(end - top + 2, 28, state)
      XCTAssertGreaterThanOrEqual(last - first, 27, state)
      XCTAssertGreaterThanOrEqual(first, top - 2.5, "\(state): the target covers the title's line")
      XCTAssertLessThanOrEqual(last, end, "\(state): the target covers what is below")
    }
  }

  private func count(of row: Row) -> XCUIElement {
    let title = app.staticTexts[row.title].firstMatch
    XCTAssertTrue(bring(title), "\(row.title) can't be reached")
    let count = cell(of: row).buttons[row.count].firstMatch
    XCTAssertTrue(count.waitForExistence(timeout: 5), "\(row.title) doesn't say \(row.count)")
    XCTAssertTrue(bring(count), "\(row.count) can't be reached")
    return count
  }

  private func cell(of row: Row) -> XCUIElement {
    app.cells.containing(.staticText, identifier: row.title).firstMatch
  }

  private func names(in row: Row) -> XCUIElement { cell(of: row).staticTexts[firstName].firstMatch }

  private func show(_ row: Row, isOpen: Bool) {
    guard names(in: row).exists != isOpen else { return }
    let count = cell(of: row).buttons[row.count].firstMatch.frame
    tap(CGPoint(x: count.midX, y: count.midY))
    XCTAssertTrue(waitUntil(5) { self.names(in: row).exists == isOpen }, "\(row.title) doesn't toggle")
  }

  private func isShown(_ row: Row) -> Bool { app.navigationBars[row.title].exists }

  /// On an iPad a session is always beside the list, so another one is opened there.
  private func openAnother() {
    guard isPad, !app.navigationBars[without].exists else { return }
    let other = app.collectionViews.firstMatch.staticTexts[without].firstMatch
    XCTAssertTrue(other.exists && other.isHittable, "\(without) isn't in sight")
    other.tap()
    XCTAssertTrue(isOpen(without))
  }

  private func at(_ point: CGPoint) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
  }

  private func drag(from start: CGPoint, by width: CGFloat) {
    at(start).press(
      forDuration: 0.05, thenDragTo: at(CGPoint(x: start.x + width, y: start.y)), withVelocity: .slow,
      thenHoldForDuration: 0.3)
  }

  private func tap(_ point: CGPoint) {
    at(point).tap()
    usleep(400_000)
  }
}

extension SessionListTestCase {
  /// Scrolls until the element is clear of the bars. A frame is read from a snapshot, because asking an element that
  /// the list just took away for its frame fails the test.
  func bring(_ element: XCUIElement) -> Bool {
    let (top, bottom) = (120.0, app.frame.height - 90)
    for _ in 0..<40 {
      let frame = (try? element.snapshot())?.frame ?? .zero
      if !frame.isEmpty, frame.minY > top, frame.maxY < bottom { return true }
      let isAbove = !frame.isEmpty && frame.minY <= top
      let side = isPad ? 0.15 : 0.5
      app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: isAbove ? 0.45 : 0.6))
        .press(
          forDuration: 0.05,
          thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: isAbove ? 0.6 : 0.4)))
    }
    return false
  }
}
