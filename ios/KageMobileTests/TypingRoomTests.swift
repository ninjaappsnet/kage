import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum TerminalDraft: CaseIterable {
  case short
  case shortUnderTheWords
  case long
  case longUnderTheWords

  var text: String {
    switch self {
    case .short, .shortUnderTheWords: "Shorter, please"
    case .long, .longUnderTheWords: String(repeating: "Please read this log. ", count: 100)
    }
  }

  var problem: String? {
    switch self {
    case .short, .long: nil
    case .shortUnderTheWords, .longUnderTheWords: TypingLongPasteTests.words
    }
  }
}

/// The terminal's message box, where the room is short.
@MainActor
@Suite(.serialized)
struct TypingRoomTests {
  nonisolated private static let sizes: [UIContentSizeCategory] = [
    .large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
  ]

  private static func shown(
    _ draft: TerminalDraft, _ size: UIContentSizeCategory, _ lock: TypingContent.Lock = .unlocked
  ) async throws -> (ShownTyping, ComposeTextView) {
    let content = TypingContent(lock: lock, isReady: lock == .unlocked, inputProblem: draft.problem)
    let shown = try ShownTyping(content, hasHardwareKeyboard: false)
    shown.window.window.traitOverrides.preferredContentSizeCategory = size
    try shown.standsUnderATitleBar(on: shown.window.window.screen.bounds.size)
    shown.model.draft = draft.text
    let isThere = await shown.window.becomes { shown.window.first(ComposeTextView.self)?.text == draft.text }
    try #require(isThere)
    return (shown, try #require(shown.window.first(ComposeTextView.self)))
  }

  private static func rests(_ shown: ShownTyping, _ box: ComposeTextView) async {
    await shown.window.standsStill { [box.frameInWindow.minY, box.frameInWindow.maxY, box.contentOffset.y] }
  }

  @Test(.timeLimit(.minutes(1)), arguments: TerminalDraft.allCases, sizes)
  func overTheKeyboardTheBoxAndSendStandWholeAboveIt(
    _ draft: TerminalDraft, _ size: UIContentSizeCategory
  ) async throws {
    let (shown, box) = try await Self.shown(draft, size)
    let keyboard = try ScreenKeyboard()
    try #require(box.becomeFirstResponder())
    try #require(await shown.window.becomes { keyboard.isUp }, "\(keyboard.whyItIsAway(in: shown.window.window))")
    await Self.rests(shown, box)
    let send = try #require(await AccessibilityClient(shown.window).finds("Send")).accessibilityFrame
    let places = "keys \(keyboard.top), box \(box.frameInWindow), Send \(send)"
    #expect(abs(keyboard.top - 8 - box.frameInWindow.maxY) <= 0.5, "\(places)")
    #expect(send.maxY <= keyboard.top - 7.5, "\(places)")
    box.resignFirstResponder()
    _ = await shown.window.becomes(within: 3) { !keyboard.isUp }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [TypingContent.Lock.unlocked, .locked], sizes)
  func aBoxThatGaveWayShowsWholeLinesFromTheFirstOn(
    _ lock: TypingContent.Lock, _ size: UIContentSizeCategory
  ) async throws {
    let (shown, box) = try await Self.shown(.longUnderTheWords, size, lock)
    let window = shown.window.window
    await Self.rests(shown, box)
    let usual = box.bounds.height
    var timesGiven = 0
    for height in stride(from: window.bounds.height, to: 300, by: -11) {
      window.frame.size.height = height
      await Self.rests(shown, box)
      guard box.bounds.height < usual - 1 else { continue }
      timesGiven += 1
      if let wrong = box.wrongWithItsLines { Issue.record("in \(height) points: \(wrong)") }
    }
    #expect(timesGiven > 1, "it gave way \(timesGiven) times")
    #expect(box.text == TerminalDraft.longUnderTheWords.text)
  }

  @Test(.timeLimit(.minutes(1)), arguments: sizes)
  func aTapBringsAllLinesOfABoxThatGaveWayBack(_ size: UIContentSizeCategory) async throws {
    let (shown, box) = try await Self.shown(.longUnderTheWords, size)
    let keyboard = try ScreenKeyboard(staysAway: true)
    defer { withExtendedLifetime(keyboard) {} }
    await Self.rests(shown, box)
    let whole = box.bounds.height
    shown.window.window.frame.size.height = 340
    await Self.rests(shown, box)
    let given = box.bounds.height
    try #require(given < whole, "it never gave way: \(given) of \(whole)")
    try #require(box.becomeFirstResponder())
    await Self.rests(shown, box)
    #expect(box.bounds.height >= whole - 1, "\(box.bounds.height) of \(whole)")
    #expect(box.contentSize.height > whole, "only \(box.contentSize.height) of its lines are there")
    box.resignFirstResponder()
    await Self.rests(shown, box)
    #expect(box.bounds.height <= given + 1)
    #expect(box.wrongWithItsLines == nil, "\(box.wrongWithItsLines ?? "")")
    #expect(box.text == TerminalDraft.longUnderTheWords.text)
  }
}
