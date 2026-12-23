import Testing
import UIKit

@testable import KageMobileKit

/// What became of the last tap on a card that Claude no longer asks.
nonisolated enum CardEnding: CaseIterable {
  case allowed
  case refused
  case answered
  case unknownDecision
  case unknownAnswer
  case notSent
  case otherFirst
  case onItsWay
  case untouched

  var foot: String {
    switch self {
    case .allowed: "Allow Once sent to Claude."
    case .refused: "Don't Allow sent to Claude."
    case .answered: "Sent to Claude."
    case .unknownDecision, .unknownAnswer: "It isn't known whether the answer arrived. Claude no longer asks this."
    case .notSent: "Not sent. Claude no longer asks this."
    case .otherFirst: "Another answer was sent first. Claude no longer asks this."
    case .onItsWay: "Sending…"
    case .untouched: "Claude no longer asks this."
    }
  }

  /// What the card said about the tap while it was live.
  var line: String? {
    switch self {
    case .allowed, .refused, .answered: "Sent to Claude"
    case .unknownDecision, .unknownAnswer: "It isn't known whether the answer arrived."
    case .notSent: "No longer open. Nothing was sent."
    case .otherFirst: "Another answer was sent first"
    case .onItsWay: "Sending…"
    case .untouched: nil
    }
  }

  var isDecision: Bool { [.allowed, .refused, .unknownDecision, .notSent, .untouched].contains(self) }

  var body: String? {
    switch self {
    case .untouched: nil
    case .refused: "Don't allow this command"
    default: isDecision ? "Allow this command once" : "Which colour? Red"
    }
  }

  var reply: Result<KageSSHOutput, any Error>? {
    switch self {
    case .allowed, .refused, .answered: .success(AnswerSamples.reply(.sent))
    case .unknownDecision, .unknownAnswer: .failure(KageSSHError.closed)
    case .notSent: .success(AnswerSamples.reply(.closed))
    case .otherFirst: .success(AnswerSamples.reply(.other))
    case .onItsWay, .untouched: nil
    }
  }
}

extension ShownCard {
  fileprivate func ends(_ ending: CardEnding) async throws {
    if ending.isDecision {
      try await list([AllowSamples.request(1, AllowSamples.long)])
      try #require(await reader.finds("Allow Once") != nil, "\(reader.labels.suffix(10))")
    } else {
      try await list([AnswerSamples.request(1, AnswerSamples.colour)])
      try await pick("Red")
    }
    if ending != .untouched {
      if ending.isDecision { try await settleWhole() } else { await settle() }
      try await chat.tap(ending.isDecision ? (ending == .refused ? "Don't Allow" : "Allow Once") : "Send to Claude")
      try #require(await chat.goesOut())
      if let reply = ending.reply { app.typing.answerRun(reply) }
      let line = try #require(ending.line)
      try #require(await shows(line), "\(reader.labels.suffix(10))")
    }
    app.mac.list(ClaudeRequestList(requests: []))
    try #require(await reader.finds("Done") != nil, "\(reader.labels.suffix(10))")
    await passes()
  }

  fileprivate func isBetweenTheBars(_ label: String) throws -> Bool {
    let frame = try #require(frame(label), "\(label) isn't there: \(reader.labels.suffix(10))")
    return try frame.minY >= barBottom() - 1 && frame.maxY <= boxTop() + 1
  }

  /// A window as high as what a keyboard leaves of the screen.
  fileprivate func isOverAKeyboard() throws {
    let window = app.window.window
    let screen = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
    window.frame = CGRect(x: 0, y: 0, width: screen.width, height: screen.height - 330)
  }

  fileprivate func indicatorIsShown() throws -> Bool {
    let scroll = try #require(cardScroll)
    return scroll.subviews.contains {
      String(describing: type(of: $0)).contains("ScrollIndicator") && $0.alpha > 0 && !$0.isHidden
    }
  }

  private var cardScroll: UIScrollView? {
    app.window.window.all(UIScrollView.self).first { !($0 is UICollectionView) && !($0 is UITextView) }
  }
}

extension ChatAnswerCardTests {
  @Test(
    .timeLimit(.minutes(1)), arguments: CardEnding.allCases,
    [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theFootOfAClosedCardSaysWhatBecameOfTheTap(_ ending: CardEnding, _ text: UIContentSizeCategory) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.ends(ending)
    #expect(try card.isBetweenTheBars(ending.foot), "\(card.places)")
    #expect(try card.isBetweenTheBars("Done"), "\(card.places)")
    #expect(try #require(card.frame(ending.foot)).minY >= card.seen().maxY - 1, "the words scroll with the card")
    if let line = ending.line {
      #expect(card.reader.all(line).count == (line == ending.foot ? 1 : 0), "the outcome is said twice")
    }
    #expect(card.reader.element("Your answer") != nil || ending == .untouched, "\(card.reader.labels.suffix(10))")
    if let body = ending.body { #expect(card.reader.element(body) != nil, "\(card.reader.labels.suffix(10))") }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [CardEnding.unknownDecision, .allowed])
  func aClosedCardIsPutAwayOverAKeyboardAtTheLargestText(_ ending: CardEnding) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(.accessibilityExtraExtraExtraLarge)
    try await card.ends(ending)
    try card.isOverAKeyboard()
    #expect(await card.app.window.becomes(within: 3) { (try? card.isBetweenTheBars("Done")) == true }, "\(card.places)")
    #expect(try card.boxBottom() <= card.app.window.window.bounds.maxY, "the message box is pushed off: \(card.places)")
    let words = try #require(card.frame(ending.foot))
    #expect(try words.minY >= card.barBottom() - 1, "the outcome begins at \(words): \(card.places)")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge], [true, false])
  func aCardOutranksTheWordsOfANoticeOverAKeyboard(_ text: UIContentSizeCategory, _ staysLive: Bool) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.chat.write("Yes, do it")
    try await card.chat.tap("Send")
    try #require(await card.chat.goesOut())
    try card.chat.answer(.notTyped(.waiting))
    try #require(await card.reader.finds { $0.hasPrefix("Not sent: Claude is waiting") } != nil)
    card.use(text)
    try card.isOverAKeyboard()
    try await card.list([AllowSamples.request(1, AllowSamples.long)])
    try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels.suffix(10))")
    if !staysLive {
      card.app.mac.list(ClaudeRequestList(requests: []))
      try #require(await card.reader.finds("Done") != nil)
    }
    await card.passes()
    let (bar, bottom) = (try card.barBottom(), card.app.window.window.bounds.maxY)
    #expect(try card.boxBottom() <= bottom, "the message box is pushed off: \(card.places)")
    let terminal = try #require(card.frame("Open Terminal"))
    #expect(try terminal.maxY <= card.boxTop() && terminal.minY >= bar, "Open Terminal is at \(terminal)")
    if staysLive {
      let seen = try card.seen()
      #expect(seen.height >= 0.35 * (bottom - bar), "the card has \(seen.height) of \(bottom - bar): \(card.places)")
      #expect(card.app.state.projects.chatAnswer.card?.view != nil, "it doesn't count as seen")
    } else {
      #expect(try #require(card.frame("Done")).maxY <= terminal.minY, "\(card.places)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aCardTallerThanItsRoomFlashesItsScrollIndicatorAndStaysAtItsTop(_ isTall: Bool) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AllowSamples.request(1, isTall ? AllowSamples.long : AllowSamples.short)])
    try #require(await card.app.window.becomes { (try? card.seen()) != nil })
    let hasFlashed = await card.app.window.becomes(within: 2) { (try? card.indicatorIsShown()) == true }
    #expect(hasFlashed == isTall)
    let (seen, title) = try (card.seen(), #require(card.frame(ChatAllowWords.title)))
    #expect(title.minY >= seen.minY, "the app scrolled the card")
  }
}
