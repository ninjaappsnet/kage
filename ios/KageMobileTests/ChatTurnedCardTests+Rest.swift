import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension ChatTurnedCardTests {
  /// The system scrolls to a field that gets the keyboard, past everything above it, in as many steps as it has time to
  /// draw. The time is the test's own, so it doesn't matter how busy the Mac is.
  @Test(.timeLimit(.minutes(1)), arguments: [(each: 0.01, end: CGFloat(400)), (each: 0.2, end: 3_600)])
  func aKeyGoesOnFromWhatStoodStillAndNotFromWhatRushedPast(each: CFTimeInterval, end: CGFloat) async throws {
    let card = try RowsOnACard()
    try await card.stands(for: 0.2)
    for top in stride(from: CGFloat(0), through: 3_600, by: 100) {
      card.scroll.contentOffset.y = top
      try await card.stands(for: each)
    }
    card.scroll.contentOffset.y = 0
    try await card.stands(for: 0.2)
    card.lines.moves(by: .end)
    #expect(await card.comesToRest() == end)
  }

  /// iOS says more than once that the keyboard came, and by then a key may be moving the card.
  @Test(.timeLimit(.minutes(1)))
  func aKeyboardSaidToHaveComeAgainLeavesAKeyItsWay() async throws {
    let card = try RowsOnACard()
    card.hasAFieldWithTheKeyboard()
    try await card.stands(for: 0.2)
    card.lines.moves(by: .end)
    try #require(card.scroll.isScrollAnimating, "the key moves nothing")
    NotificationCenter.default.post(name: UIResponder.keyboardDidShowNotification, object: nil)
    #expect(await card.comesToRest() == 400)
  }

  /// The row cut off at the card's top wraps anew just as the card gets less room.
  @Test(.timeLimit(.minutes(1)))
  func theTypedLineStaysInSightWhenTheRowCutOffAtTheTopIsLaidOutAnew() async throws {
    let card = try RowsOnACard()
    try await card.isTypedInBelowACutRow(after: 0.2)
    try await card.isLaidOutAnewInLessRoom()
    #expect(card.showsTheTypedLine, "the card stands at \(card.scroll.contentOffset.y)")
  }

  /// In a room that low nothing counts as shown, and the finger took the card past those rows.
  @Test(.timeLimit(.minutes(1)))
  func theTypedLineStaysInSightWhenItWasReachedInARoomTooLowToRead() async throws {
    let card = try RowsOnACard()
    card.scroll.frame.size.height = ChatAnswerSight.lowestRoom - 14
    card.scroll.contentOffset.y = 3_900
    try await card.stands(for: 0.2)
    card.hasAFieldWithTheKeyboard()
    try await card.stands(for: 0)
    card.scroll.frame.size.height = 280
    card.scroll.contentOffset.y = 3_720
    try await card.stands(for: 0)
    card.scroll.frame.size.height = 100
    try await card.stands(for: 0)
    #expect(card.showsTheTypedLine, "the card stands at \(card.scroll.contentOffset.y)")
    #expect(!card.rows[93].isShown, "a row counts as shown that was only passed")
  }

  /// It was there for less than 0.1 s, or with something over it.
  @Test(.timeLimit(.minutes(1)), arguments: [(seconds: 0.05, isCovered: false), (seconds: 0.2, isCovered: true)])
  func theTypedLineNeverTakesTheCardPastRowsItNeverStoodAt(seconds: CFTimeInterval, isCovered: Bool) async throws {
    let card = try RowsOnACard()
    if isCovered { try card.isCovered() }
    try await card.isTypedInBelowACutRow(after: seconds)
    try await card.isLaidOutAnewInLessRoom()
    try await card.stands(for: 0.2)
    try await card.stands(for: 0.2)
    #expect(card.scroll.contentOffset.y == 3_558)
  }
}

/// A hundred rows of 40 points in a room of 400.
@MainActor
private final class RowsOnACard {
  let lines: CardLines
  let scroll = UIScrollView(frame: CGRect(x: 0, y: 100, width: 300, height: 400))
  private let shown: ShownWindow
  let rows = (0..<100).map { _ in CardLines.Row() }
  private let time: Time
  private var field: UITextView?
  private var passes: MainLoopPasses?
  private var passed = 0

  init() throws {
    shown = try ShownWindow(Color.clear)
    let time = Time()
    self.time = time
    lines = CardLines { time.now }
    let content = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 4_000))
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.contentSize = content.bounds.size
    scroll.addSubview(content)
    shown.window.addSubview(scroll)
    lines.watch(content)
    for (index, row) in rows.enumerated() {
      lines.place(row, CardLines.Span(top: CGFloat(index) * 40, bottom: CGFloat(index + 1) * 40))
    }
    passes = MainLoopPasses { [weak self] in self?.passed += 1 }
  }

  nonisolated deinit {}

  /// Below what is in sight.
  func hasAFieldWithTheKeyboard() {
    let field = UITextView(frame: CGRect(x: 0, y: 3_900, width: 300, height: 40))
    scroll.subviews.first?.addSubview(field)
    self.field = field
    NotificationCenter.default.post(name: UITextView.textDidBeginEditingNotification, object: field)
  }

  func isCovered() throws {
    let root = try #require(shown.window.rootViewController)
    root.present(UIViewController(), animated: false)
    try #require(Presentations.cover(scroll), "nothing lies over the card")
  }

  /// The row from 3,560 to 3,600 is cut off at 3,590.
  func isTypedInBelowACutRow(after seconds: CFTimeInterval) async throws {
    scroll.contentOffset.y = 3_590
    try await stands(for: seconds)
    hasAFieldWithTheKeyboard()
    try #require(showsTheTypedLine)
    try await stands(for: 0)
  }

  func isLaidOutAnewInLessRoom() async throws {
    scroll.frame.size.height = 100
    lines.place(rows[89], CardLines.Span(top: 3_558, bottom: 3_600))
    try await stands(for: 0)
  }

  var showsTheTypedLine: Bool {
    guard let field, let end = field.selectedTextRange?.end else { return false }
    let cursor = field.convert(field.caretRect(for: end), to: scroll)
    return cursor.minY >= scroll.bounds.minY && cursor.maxY <= scroll.bounds.maxY
  }

  func stands(for seconds: CFTimeInterval) async throws {
    try await isLookedAt()
    time.now += seconds
    try await isLookedAt()
  }

  func comesToRest() async -> CGFloat {
    var (last, frames) = (CGFloat.infinity, 0)
    _ = await shown.becomes(within: 5) {
      frames = scroll.contentOffset.y == last ? frames + 1 : 0
      last = scroll.contentOffset.y
      return frames >= 20 && last > 0
    }
    return scroll.contentOffset.y
  }

  private func isLookedAt() async throws {
    let before = passed
    try #require(await shown.becomes { passed >= before + 4 })
  }

  @MainActor
  private final class Time {
    var now: CFTimeInterval = 1_000

    nonisolated deinit {}
  }
}
