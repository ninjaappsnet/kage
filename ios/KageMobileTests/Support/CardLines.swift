import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// A card of 120 numbered lines, of each kind Claude can ask with.
nonisolated enum LongCard: CaseIterable {
  case command
  case change
  case plan
  case approvablePlan
  case questions

  /// Those with a button that waits for every line.
  static let allowed: [LongCard] = [.command, .change, .approvablePlan]
  static let count = 120

  private static let lines = lines(count)

  private static func lines(_ count: Int) -> [String] {
    (1...count).map { "echo step \($0) of a made-up text that is long enough to wrap here" }
  }

  @MainActor private static func command(_ lines: [String], _ number: Int) -> ClaudeRequest {
    AllowSamples.request(
      number, ClaudeCommand(text: lines.joined(separator: "\n"), folder: "/Users/someone/project"))
  }

  /// A command, or a new file, of fewer lines.
  @MainActor static func shorter(_ count: Int, isChange: Bool = false) -> ClaudeRequest {
    isChange ? ChangeSamples.request(1, ChangeSamples.created(lines(count))) : command(lines(count), 1)
  }

  var lastButton: String { self == .approvablePlan ? ClaudeModeAfterPlan.auto.button : "Allow Once" }

  @MainActor var request: ClaudeRequest { request(1) }

  @MainActor func request(_ number: Int) -> ClaudeRequest {
    switch self {
    case .command: Self.command(Self.lines, number)
    case .change: ChangeSamples.request(number, ChangeSamples.created(Self.lines))
    case .plan: PlanSamples.request(number, Self.lines.joined(separator: "\n"))
    case .approvablePlan: PlanSamples.approvable(.auto, number, Self.lines.joined(separator: "\n"))
    case .questions:
      ClaudeRequest(
        id: AnswerSamples.request(number).id,
        questions: stride(from: 0, to: Self.count, by: 10).map { start in
          ClaudeQuestion(
            text: "Which one?", header: "One",
            options: Self.lines[start..<(start + 10)].map { .init(label: $0, description: "Made up") },
            allowsSeveral: true)
        })
    }
  }
}

/// With a hardware keyboard, the one on the screen stays away.
nonisolated enum KeyboardPlace: CaseIterable {
  case onTheScreen
  case away
}

struct LinesInSight {
  /// The first line of which any part is in sight.
  var first = 0
  /// The lines that are wholly in sight.
  var whole: Set<Int> = []
}

extension ShownCard {
  static func long(_ kind: LongCard, _ size: UIContentSizeCategory = .large) async throws -> ShownCard {
    try await showing(kind.request, of: LongCard.count, size)
  }

  static func showing(
    _ request: ClaudeRequest, of count: Int, _ size: UIContentSizeCategory = .large,
    before: @MainActor (ShownCard) async throws -> Void = { _ in }
  ) async throws -> ShownCard {
    let card = try await ShownCard(answering: .withApprovals())
    try card.fillsTheScreen()
    card.use(size)
    try await before(card)
    try await card.list([request])
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    try #require(await card.reader.finds { $0.contains("step \(count) ") } != nil)
    _ = try await card.chat.box()
    await card.rests()
    return card
  }

  static func watched(_ request: ClaudeRequest, of count: Int) async throws -> (ShownCard, StandstillLooks) {
    var looks: StandstillLooks?
    let card = try await showing(request, of: count) { looks = StandstillLooks(of: $0) }
    return (card, try #require(looks))
  }

  var scrolling: UIScrollView? {
    app.window.window.all(UIScrollView.self).first { !($0 is UICollectionView) && !($0 is UITextView) }
  }

  func linesInSight() throws -> LinesInSight {
    let seen = try seen()
    var lines = LinesInSight(first: .max)
    for element in AccessibilityClient.elements(in: app.window.window) {
      guard let match = (element.accessibilityLabel ?? "").firstMatch(of: #/step (\d+) /#), let line = Int(match.1)
      else {
        continue
      }
      let frame = element.accessibilityFrame
      if frame.maxY > seen.minY + 2 { lines.first = min(lines.first, line) }
      if frame.minY >= seen.minY - 1, frame.maxY <= seen.maxY + 1 { lines.whole.insert(line) }
    }
    return lines
  }

  var isAtItsEnd: Bool {
    guard let scroll = scrolling else { return false }
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    return scroll.contentOffset.y >= end - 2
  }

  func scroll(toPart part: CGFloat) throws {
    let scroll = try #require(scrolling)
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    let top = -scroll.adjustedContentInset.top
    scroll.setContentOffset(CGPoint(x: 0, y: top + (max(end, top) - top) * part), animated: false)
  }

  /// The settling time, more than once, because one part of the card may be heard after the other.
  func settlesAgain() async {
    for _ in 0..<3 {
      await settle()
      await passes()
    }
  }

  /// The window gets the screen's size a moment before, and UIKit lays the chat out for that in an animation.
  func windowSettles() async throws {
    let (box, window) = (try await chat.box(), app.window.window)
    let isSettled = await app.window.becomes {
      let isAnimated = sequence(first: box as UIView, next: \.superview).contains {
        $0.layer.animationKeys()?.isEmpty == false
      }
      return !isAnimated && box.frameInWindow.maxY <= window.bounds.maxY - window.safeAreaInsets.bottom
    }
    try #require(isSettled, "the message box at \(box.frameInWindow), the window \(window.bounds)")
    await rests()
  }

  /// Until the card stands still, or the message box where there is no card.
  func rests() async {
    await app.window.standsStill {
      guard let card = scrolling else {
        return app.window.first(ComposeTextView.self).map(\.frameInWindow).map { [$0.minY, $0.maxY] } ?? []
      }
      let room = (try? seen()) ?? .zero
      return [card.contentOffset.y, card.contentSize.height, room.minX, room.minY, room.width, room.height]
    }
  }

  /// The system scrolls to a field a moment after it gets the keyboard.
  func takesTheKeyboard(_ field: UITextView, _ place: KeyboardPlace) async throws -> ScreenKeyboard {
    let keyboard = try ScreenKeyboard(staysAway: place == .away)
    try #require(field.becomeFirstResponder())
    _ = await app.window.becomes(within: 1) { false }
    await rests()
    try #require(keyboard.isUp == (place == .onTheScreen), "the keyboard is up: \(keyboard.isUp)")
    return keyboard
  }

  /// The first line in sight is still the first one, or the one before it. A card at its end may show more above.
  func keepsItsLine(
    _ name: String, at place: SourceLocation = #_sourceLocation, while change: () async throws -> Void
  ) async throws {
    let before = try linesInSight().first
    try await change()
    await rests()
    let after = try linesInSight().first
    #expect(after <= before, "\(name): line \(before) was the first in sight, then \(after)", sourceLocation: place)
    #expect(
      after >= before - 1 || isAtItsEnd, "\(name): line \(before) was the first in sight, then only \(after)",
      sourceLocation: place)
  }

  /// Turns the phone on its side, and upright again whatever happens.
  func onItsSide(_ body: () async throws -> Void) async throws { try await app.window.onItsSide(body) }

  func turn(to orientation: UIInterfaceOrientationMask) async throws { try await app.window.turn(to: orientation) }

  /// On an iPad: the list of tabs beside the chat, as its button in the bar does it.
  func showsTheListOfTabs(_ isShown: Bool) async throws {
    let root = try #require(app.window.window.rootViewController)
    let split = try #require(Self.split(in: root), "no split view")
    if isShown { split.show(.primary) } else { split.hide(.primary) }
    let list = 200.0
    let isDone = await app.window.becomes {
      app.window.first(ComposeTextView.self).map { ($0.frameInWindow.minX > list) == isShown } == true
    }
    try #require(isDone, "the list of tabs stays as it was, \(places)")
    if !isShown { try #require(await app.window.becomes { listIsDrawnTo <= 0 }, "the list is still on its way") }
  }

  /// The right edge of the list of tabs as it is on the screen now, also on its way.
  var listIsDrawnTo: CGFloat {
    let split = app.window.window.rootViewController.flatMap(Self.split)
    guard let list = split?.viewController(for: .primary)?.view, list.window != nil,
      let drawn = list.layer.presentation()
    else { return 0 }
    return drawn.convert(drawn.bounds, to: app.window.window.layer.presentation()).maxX
  }

  static func split(in controller: UIViewController) -> UISplitViewController? {
    controller as? UISplitViewController ?? controller.children.lazy.compactMap { split(in: $0) }.first
  }
}
