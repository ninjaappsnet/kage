import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// What became of the words written on a plan's card.
nonisolated enum PlanEnding: CaseIterable {
  case sent
  case untouched
  case notSent
  case otherFirst
  case unknown
  case withoutWords

  var foot: String {
    switch self {
    case .sent: "Sent to Claude. It goes on with your words."
    case .untouched, .notSent: "No longer open. Nothing was sent. Your words are still here to copy."
    case .otherFirst: "Another answer was sent first. Claude no longer asks this."
    case .unknown: "It isn't known whether the answer arrived. Claude no longer asks this."
    case .withoutWords: "Claude no longer asks this."
    }
  }

  /// What the card says while it is live.
  var line: String? {
    switch self {
    case .sent: foot
    case .notSent: "No longer open. Nothing was sent."
    case .otherFirst: "Another answer was sent first"
    case .unknown: "It isn't known whether the answer arrived."
    case .untouched, .withoutWords: nil
    }
  }

  var reply: Result<KageSSHOutput, any Error>? {
    switch self {
    case .sent: .success(AnswerSamples.reply(.sent))
    case .notSent: .success(AnswerSamples.reply(.closed))
    case .otherFirst: .success(AnswerSamples.reply(.other))
    case .unknown: .failure(KageSSHError.closed)
    case .untouched, .withoutWords: nil
    }
  }
}

private enum Words {
  static let field = "Tell Claude what to change"
  static let button = "Send Back"
  static let approving =
    "To approve the plan, use the terminal: that also decides what Claude may do without asking."
  static let tooLong = "Too long to send: at most 4,000 characters."
  static let control = "Can't be sent: the text holds control characters."
  static let mine = "Leave the second step out."
}

extension ShownCard {
  fileprivate static func withAPlan(
    _ plan: String = PlanSamples.long, _ size: UIContentSizeCategory = .large,
    _ activity: MacSnapshot.Activity = .idle
  ) async throws -> ShownCard {
    let card = try await ShownCard(answering: .withPlans(activity))
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([PlanSamples.request(1, plan)])
    try #require(await card.app.window.becomes { card.allowing != nil })
    try #require(await card.reader.finds(Words.field) != nil, "\(card.reader.labels.suffix(12))")
    return card
  }

  fileprivate func write(_ words: String) async throws {
    app.send(.projects(.chatAnswer(.refusalWordsChanged(words))))
    try #require(await app.window.becomes { allowing?.refusalWords == words })
    await passes()
  }

  fileprivate func settlesInSight() async throws {
    try #require(await app.window.becomes { allowing?.view != nil }, "\(places)")
    await settle()
    try #require(await app.window.becomes { allowing?.isSettled == true })
    await passes()
  }

  fileprivate func ends(_ ending: PlanEnding) async throws {
    if ending != .withoutWords { try await write(Words.mine) }
    if let reply = ending.reply {
      try await settlesInSight()
      try await chat.tap(Words.button)
      try #require(await chat.goesOut())
      app.typing.answerRun(reply)
      let line = try #require(ending.line)
      #expect(await shows(line), "\(reader.labels.suffix(10))")
    }
    app.mac.list(ClaudeRequestList(requests: []))
    try #require(await reader.finds("Done") != nil, "\(reader.labels.suffix(10))")
    await passes()
  }

  /// How many lines of the plan are wholly in sight.
  fileprivate func linesInSight(of plan: String) throws -> Int {
    let seen = try seen().insetBy(dx: 0, dy: -1)
    let lines = Set(plan.split(separator: "\n").map(String.init))
    return reader.labels.filter(lines.contains).compactMap { frame($0) }.count { seen.contains($0) }
  }
}

extension ChatPlanTests {
  @Test(.timeLimit(.minutes(5)), arguments: UIContentSizeCategory.allSizes, [false, true])
  func theFieldAndSendBackStandBelowWhatScrollsInSight(
    _ size: UIContentSizeCategory, _ isTyping: Bool
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    if isTyping { try card.isOverAKeyboard() }
    for words in ["", Words.mine, String(repeating: "word ", count: 780)] {
      try await card.write(words)
      let isInSight = await card.app.window.becomes(within: 3) {
        (try? card.boxBottom()).map { $0 <= card.app.window.window.bounds.maxY + 1 } == true
      }
      #expect(isInSight, "the message box is pushed off: \(card.places)")
      for label in [Words.field, Words.button] {
        #expect(try card.isBetweenTheBars(label), "\(label) with \(words.count) letters: \(card.places)")
        #expect(try #require(card.frame(label)).minY >= card.seen().maxY - 1, "\(label) scrolls with the plan")
      }
    }
    try await card.write("")
    let isLarge = size.isAccessibilityCategory
    let title = try #require(card.frame(PlanSamples.title))
    #expect(try title.minY >= card.seen().minY - 1 && title.minY < card.seen().maxY, "the app scrolled the card")
    if isTyping, isLarge {
      let row = UIFont.preferredFont(
        forTextStyle: .callout, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
      ).lineHeight
      #expect(try card.seen().height >= row, "no whole line stands above the field: \(card.places)")
    } else if !isLarge {
      let first = try #require(card.frame("# Three hundred lines"))
      try card.scroll(by: max(0, first.minY - card.seen().minY - 1))
      await card.passes()
      let lines = try card.linesInSight(of: PlanSamples.long)
      #expect(lines >= 3, "\(lines) lines of the plan are in sight: \(card.places)")
    }
    #expect(card.allowing?.view != nil, "it doesn't count as seen")
  }

  @Test(.timeLimit(.minutes(2)), arguments: UIContentSizeCategory.allSizes)
  func theCardSaysOnceWhereAPlanIsApprovedAndOffersTheTerminalOnce(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size, .awaitingInput)
    #expect(card.reader.all(Words.approving).count == 1, "\(card.reader.labels)")
    #expect(card.reader.all("Open Terminal").count == 1, "\(card.reader.labels)")
    let isUnderTheTitle = size >= .extraExtraExtraLarge
    let expected =
      isUnderTheTitle
      ? [PlanSamples.title, Words.approving, "Open Terminal", Words.field, Words.button]
      : [PlanSamples.title, Words.field, Words.button, Words.approving, "Open Terminal"]
    #expect(card.reader.labels.filter(expected.contains) == expected)
    if isUnderTheTitle {
      let (seen, title) = try (card.seen(), #require(card.frame(PlanSamples.title)))
      #expect(title.maxY <= seen.maxY + 1, "the title is cut: \(card.places)")
      #expect(try #require(card.frame(Words.approving)).minY < seen.maxY, "the sentence begins out of sight")
    } else {
      #expect(try card.isBetweenTheBars(Words.approving) && card.isBetweenTheBars("Open Terminal"), "\(card.places)")
    }
    for button in ["Allow Once", "Don't Allow", "Send to Claude", "Approve"] {
      #expect(card.reader.element(button) == nil, "\(button) stands on a plan's card")
    }
    #expect(!card.reader.labels.contains { $0.localizedCaseInsensitiveContains("mode") }, "\(card.reader.labels)")
    let terminal = try #require(card.reader.element("Open Terminal"))
    #expect(terminal.accessibilityActivate())
    #expect(await card.app.window.becomes { card.app.connection?.face == .terminal })
  }

  @Test(.timeLimit(.minutes(1)))
  func onAPhoneOnItsSideTheSentenceStandsUnderTheTitleToo() async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long)
    let order = [PlanSamples.title, Words.approving, "Open Terminal", Words.field, Words.button]
    #expect(card.reader.labels.filter(order.contains) != order)
    card.app.window.window.traitOverrides.verticalSizeClass = .compact
    #expect(await card.app.window.becomes { card.reader.labels.filter(order.contains) == order }, "\(card.places)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardAtTheLargestTextFlashesItsScrollIndicator() async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, .accessibilityExtraExtraExtraLarge)
    #expect(await card.app.window.becomes(within: 2) { (try? card.indicatorIsShown()) == true })
  }

  @Test(.timeLimit(.minutes(1)))
  func theStatusLineGivesWayToAPlanAloneAndComesBackWithALaterSnapshot() async throws {
    let waits = "Claude is waiting for you."
    let card = try await ShownCard.withAPlan(PlanSamples.tidy, .large, .awaitingInput)
    #expect(card.reader.element(waits) == nil, "\(card.reader.labels)")
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels)")
    #expect(card.reader.element(waits) == nil, "\(card.reader.labels)")
    try await card.chat.tap("Done")
    try #require(await card.app.window.becomes { card.reader.element("Done") == nil })
    #expect(card.reader.element(waits) == nil, "\(card.reader.labels)")
    for _ in 0..<3 where card.app.mac.asksInFlight == 0 { await card.app.clock.advance(by: ConnectionPulse.interval) }
    try #require(await card.app.window.becomes { card.app.mac.asksInFlight == 1 })
    card.app.mac.answer(.success(MacSnapshot.withPlans(.awaitingInput).answer))
    #expect(await card.reader.finds(waits) != nil, "\(card.reader.labels)")
    #expect(card.reader.all("Open Terminal").count == 1, "\(card.reader.labels)")
    try await card.list([AllowSamples.request(2)])
    try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels)")
    #expect(card.reader.element(waits) != nil, "\(card.reader.labels)")
    let failed = try await ShownCard.withAPlan(PlanSamples.tidy, .large, .error)
    #expect(await failed.reader.finds("Claude stopped with an error.") != nil, "\(failed.reader.labels)")
  }

  @Test(.timeLimit(.minutes(2)))
  func sendBackIsOnOnlyForWordsThatCanGoAndTheCardSaysWhyNot() async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.tidy)
    #expect(await card.isEnabled(Words.button) == false)
    try await card.write(Words.mine)
    #expect(await card.isEnabled(Words.button) == false, "it takes a tap before the card settled")
    try await card.settlesInSight()
    for (words, reason) in [
      (Words.mine, nil), ("  \n", nil), (String(repeating: "a", count: 4_001), Words.tooLong),
      ("bell\u{7}", Words.control), (String(repeating: "\u{7}", count: 4_001), Words.tooLong),
      (String(repeating: "a", count: 4_000), nil),
    ] as [(String, String?)] {
      try await card.write(words)
      let isSayable = reason == nil && words != "  \n"
      #expect(await card.isEnabled(Words.button) == isSayable, "\(words.prefix(20).debugDescription)")
      for line in [Words.tooLong, Words.control] {
        #expect((card.reader.element(line) != nil) == (line == reason), "\(line) for \(words.prefix(20))")
      }
    }
    #expect(card.allowing?.refusalWords.count == 4_000)
  }

  @Test(.timeLimit(.minutes(1)))
  func wordsTypedWithTheKeyboardUpGoBackAsTheyStandAtTheTap() async throws {
    let card = try await ShownCard.withAPlan()
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    field.insertText("Leave the second")
    field.insertText(" step out.")
    try #require(await card.app.window.becomes { card.allowing?.refusalWords == Words.mine })
    #expect(field.isFirstResponder, "typing took the keyboard away")
    try await card.settlesInSight()
    try await card.chat.tap(Words.button)
    try #require(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.deny(words: Words.mine)])
    #expect(await card.shows("Sending…"), "\(card.reader.labels.suffix(10))")
    card.app.typing.answerRun(.success(AnswerSamples.reply(.sent)))
    #expect(await card.shows("Sent to Claude. It goes on with your words."), "\(card.reader.labels.suffix(10))")
    #expect(await card.isEnabled(Words.button) != true)
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: PlanEnding.allCases,
    [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theFootOfAClosedPlanSaysWhatBecameOfTheWordsAndKeepsThem(
    _ ending: PlanEnding, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    try await card.ends(ending)
    #expect(try card.isBetweenTheBars(ending.foot), "\(card.places)")
    #expect(try card.isBetweenTheBars("Done"), "\(card.places)")
    let saysSent = card.reader.labels.contains { $0.contains("Sent to Claude") }
    #expect(saysSent == (ending == .sent), "\(card.reader.labels.suffix(10))")
    #expect((card.reader.element(Words.mine) != nil) == (ending != .withoutWords), "\(card.reader.labels.suffix(10))")
    #expect((card.reader.element("Copy") != nil) == ![.sent, .withoutWords].contains(ending))
    for label in [Words.button, Words.approving, "Send Again"] {
      #expect(card.reader.element(label) == nil, "\(label) stands on a closed card")
    }
    try await card.chat.tap("Done")
    #expect(await card.app.window.becomes { card.allowing == nil && card.reader.element(PlanSamples.title) == nil })
  }

  @Test(.timeLimit(.minutes(1)), arguments: [PlanEnding.sent, .untouched])
  func theFootOfAClosedPlanIsNoTallerThanWhatItSays(_ ending: PlanEnding) async throws {
    let card = try await ShownCard.withAPlan()
    try await card.ends(ending)
    let (says, words) = try (#require(card.frame(ending.foot)), #require(card.frame(Words.mine)))
    let done = try #require(card.frame("Done"))
    #expect(try says.minY - card.seen().maxY < 24, "a gap above \(says): \(card.places)")
    #expect(done.minY - words.maxY < 24, "a gap between \(words) and Done at \(done)")
    #expect(try card.linesInSight(of: PlanSamples.long) >= 5, "\(card.places)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func aClosedFootTallerThanItsRoomFlashesItsScrollIndicatorAlsoWhenCopiedTakesRoom(
    _ size: UIContentSizeCategory
  ) async throws {
    let isTall = size.isAccessibilityCategory
    let card = try await ShownCard.withAPlan(PlanSamples.tidy, size)
    try await card.ends(.untouched)
    #expect(await card.app.window.becomes(within: 2) { card.footIndicatorIsShown } == isTall, "when it closes")
    #expect(await card.app.window.becomes(within: 5) { !card.footIndicatorIsShown }, "it stays")
    try await card.chat.tap("Copy")
    try #require(await card.reader.finds("Copied") != nil, "\(card.reader.labels.suffix(10))")
    #expect(await card.app.window.becomes(within: 2) { card.footIndicatorIsShown } == isTall, "after Copy")
    UIPasteboard.general.items = []
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func copyPutsTheWholeWordsOnThePasteboardAndOnlyThen(_ size: UIContentSizeCategory) async throws {
    let words = String(repeating: "Take step two out\u{202E}. ", count: 200)
    UIPasteboard.general.string = "before"
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    try await card.write(words)
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Copy") != nil, "\(card.reader.labels.suffix(10))")
    #expect(UIPasteboard.general.string == "before")
    #expect(try card.isBetweenTheBars("Copy") && card.isBetweenTheBars("Done"), "\(card.places)")
    try await card.chat.tap("Copy")
    #expect(await card.reader.finds("Copied") != nil, "\(card.reader.labels.suffix(10))")
    #expect(UIPasteboard.general.string == words)
    UIPasteboard.general.items = []
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
  func onANarrowScreenNothingLeavesItAndNoButtonBreaksAWord(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.tidy, size)
    try await card.write(String(repeating: "word ", count: 801))
    Self.expectWhole(try await card.watched(width: 320), width: 320)
    try await card.write(Words.mine)
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Copy") != nil, "\(card.reader.labels.suffix(10))")
    let closed = try await card.watched(width: 320)
    Self.expectWhole(closed, width: 320)
    try await card.chat.tap("Copy")
    try #require(await card.reader.finds("Copied") != nil, "\(card.reader.labels.suffix(10))")
    await card.passes()
    Self.expectWhole(closed, width: 320)
    UIPasteboard.general.items = []
  }

  /// "Copied" is the longest word of a button that has only one.
  private static func expectWhole(_ texts: DrawnTexts, width: CGFloat, _ place: SourceLocation = #_sourceLocation) {
    #expect(texts.all.allSatisfy { !$0.isCut }, "a text ends in …", sourceLocation: place)
    let rows = texts.all.flatMap(\.rows)
    #expect(
      rows.allSatisfy { $0.minX >= 0 && $0.maxX <= width + 0.5 }, "a row leaves the card at its side",
      sourceLocation: place)
    let broken = texts.all.filter { $0.characters <= "Copied".count && $0.rows.count > 1 }
    #expect(broken.isEmpty, "\(broken.map(\.rows)) break a word", sourceLocation: place)
  }

  @Test(.timeLimit(.minutes(1)))
  func theWordsStandInTheFieldAgainAfterOpenTerminalAndBack() async throws {
    let card = try await ShownCard.withAPlan()
    try await card.write(Words.mine)
    try await card.chat.tap("Open Terminal")
    try #require(await card.app.window.becomes { card.app.connection?.face == .terminal && card.allowing == nil })
    card.app.send(.projects(.macs(.element(id: card.app.paired.id, action: .faceChosen(.chat)))))
    try #require(await card.app.window.becomes { !card.app.mac.requests.isEmpty })
    card.app.mac.sendChat(.opened(ChatPages.talk(2).page(1...2)))
    try await card.list([PlanSamples.request(1, PlanSamples.long)])
    let field = try await card.ownWords()
    #expect(await card.app.window.becomes { field.text == Words.mine }, "\(field.text ?? "")")
    #expect(card.reader.element(Words.field) != nil, "the field lost its name: \(card.reader.labels.suffix(8))")
  }
}

extension ShownCard {
  /// The foot's own scroll view comes after the card's.
  fileprivate var footIndicatorIsShown: Bool {
    let scrolls = app.window.window.all(UIScrollView.self).filter { !($0 is UICollectionView) && !($0 is UITextView) }
    return scrolls.dropFirst().flatMap(\.subviews).contains {
      String(describing: type(of: $0)).contains("ScrollIndicator") && $0.alpha > 0 && !$0.isHidden
    }
  }
}

extension UIContentSizeCategory {
  fileprivate static let allSizes = DynamicTypeSize.allCases.map(UIContentSizeCategory.init)
}
