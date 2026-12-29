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

  /// iOS blurs what scrolls under a title bar, and draws anything else sharp beside and behind the title.
  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: sizes)
  func onItsSideNothingOfTheRefusalStandsSharpBesideTheTitle(_ size: UIContentSizeCategory) async throws {
    let (shown, box) = try await Self.shown(.longUnderTheWords, size)
    shown.window.window.overrideUserInterfaceStyle = .light
    try await shown.window.onItsSide {
      await Self.rests(shown, box)
      let withoutKeys = box.frameInWindow.maxY
      let keyboard = try ScreenKeyboard()
      try #require(box.becomeFirstResponder())
      try #require(await shown.window.becomes { keyboard.isUp }, "\(keyboard.whyItIsAway(in: shown.window.window))")
      await Self.rests(shown, box)
      let title = try #require(shown.title)
      let words = try #require(await AccessibilityClient(shown.window).finds(TypingLongPasteTests.words))
      let beside = words.accessibilityFrame.intersection(
        CGRect(x: 0, y: title.minY, width: title.minX - 4, height: title.height))
      let darkest = beside.isEmpty ? 255 : try shown.window.darkest(in: beside)
      let places = "title \(title), words \(words.accessibilityFrame), box \(box.frameInWindow), keys \(keyboard.top)"
      print("BESIDE \(size.rawValue): darkest \(darkest), \(places)")
      #expect(darkest > 180, "\(places)")
      #expect(box.frameInWindow.maxY < withoutKeys - 1, "the page made no room for the keys: \(places)")
      box.resignFirstResponder()
      _ = await shown.window.becomes(within: 3) { !keyboard.isUp }
    }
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

extension ShownTyping {
  fileprivate var title: CGRect? {
    window.window.first(UINavigationBar.self)?.all(UILabel.self).first { $0.text == "Session" }?.frameInWindow
  }
}

extension ShownWindow {
  /// The brightest channel of the darkest point, from 0 for black to 255.
  fileprivate func darkest(in area: CGRect) throws -> Int {
    let scale = window.traitCollection.displayScale
    let picture = PixelImage(size: window.bounds.size, scale: scale) { context in
      UIGraphicsPushContext(context)
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      UIGraphicsPopContext()
    }
    let pixels = try #require(picture).pixels(
      in: area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral)
    return try #require(pixels.map { Int($0.prefix(3).max() ?? 0) }.min())
  }
}
