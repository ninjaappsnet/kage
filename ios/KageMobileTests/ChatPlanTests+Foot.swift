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

/// A status that stands under the chat, and what it changes to while the person types.
nonisolated enum StandingStatus: CaseIterable {
  case ofClaude
  case notLive

  var first: String {
    switch self {
    case .ofClaude: "Claude is working…"
    case .notLive: "Not live. The Mac closed the connection. Trying again…"
    }
  }

  /// The one of a connection that stopped is the longest the app has words for.
  var last: String {
    switch self {
    case .ofClaude: "Claude stopped with an error."
    case .notLive: "Not live. " + KageSSHError.keyUnusable.localizedDescription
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
    _ activity: MacSnapshot.Activity = .idle, isBeforeTheChat: Bool = false
  ) async throws -> ShownCard {
    let page = isBeforeTheChat ? nil : Self.talk
    let card = try await ShownCard(showing: page, answering: .withPlans(activity))
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([PlanSamples.request(1, plan)])
    try #require(await card.app.window.becomes { card.allowing != nil })
    try #require(await card.reader.finds(Words.field) != nil, "\(card.reader.labels.suffix(12))")
    if !isBeforeTheChat { _ = try await card.chat.box() }
    return card
  }

  private static var talk: DeviceChatPage { ChatPages.talk(2).page(1...2) }

  fileprivate func chatArrives() async throws {
    app.mac.sendChat(.opened(Self.talk))
    _ = try await chat.box()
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

  @Test(.timeLimit(.minutes(2)), arguments: UIContentSizeCategory.allSizes, [false, true])
  func theCardSaysOnceWhereAPlanIsApprovedAndOffersTheTerminalOnce(
    _ size: UIContentSizeCategory, isBeforeTheChat: Bool
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size, .awaitingInput, isBeforeTheChat: isBeforeTheChat)
    if isBeforeTheChat { try await card.chatArrives() }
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

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func aPlanThatIsThereBeforeTheChatKeepsItsWordsAndTheKeyboardWhenTheMessageBoxComes(
    _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size, isBeforeTheChat: true)
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    field.insertText(Words.mine)
    try #require(await card.app.window.becomes { card.allowing?.refusalWords == Words.mine })
    try await card.settlesInSight()
    #expect(card.app.window.first(ComposeTextView.self) == nil, "the message box is there before the chat")
    #expect(await card.isEnabled(Words.button) == true)
    try await card.chatArrives()
    let box = try await card.chat.box()
    let isWhole = await card.app.window.becomes(within: 3) {
      card.footIsWhole(field, over: keyboard) && (try? card.boxBottom()).map { $0 <= keyboard.top + 1 } == true
    }
    #expect(isWhole, "\(card.footPlaces(field, over: keyboard)): \(card.places)")
    #expect(field.isFirstResponder && keyboard.isUp, "the message box took the keyboard")
    #expect(field.text == Words.mine && card.allowing?.refusalWords == Words.mine && box.text.isEmpty)
    #expect(card.allowing?.isSettled == true, "the card has to settle again")
    #expect(await card.isEnabled(Words.button) == true)
    try await card.chat.tap(Words.button)
    try #require(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.deny(words: Words.mine)])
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

extension ChatPlanTests {
  @Test(.timeLimit(.minutes(5)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
  func onAPhoneOnItsSideTheFieldAndSendBackAreWholeOverTheKeyboardAtEveryTextSize() async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long)
    try await card.onItsSide {
      let field = try await card.ownWords()
      let keyboard = try ScreenKeyboard()
      try #require(field.becomeFirstResponder())
      let screen = card.app.window.window.bounds.height
      let isTyping = await card.app.window.becomes { keyboard.top < screen - 100 }
      try #require(isTyping, "no keyboard is on the screen")
      for size in UIContentSizeCategory.allSizes {
        card.use(size)
        for words in ["", Words.mine, String(repeating: "word ", count: 780)] {
          try await card.write(words)
          let isWhole = await card.app.window.becomes(within: 3) { card.footIsWhole(field, over: keyboard) }
          let places = card.footPlaces(field, over: keyboard)
          #expect(isWhole, "\(size.rawValue), \(words.count) letters: \(places)")
        }
        let (words, button) = try (#require(card.frame(Words.field)), #require(card.frame(Words.button)))
        #expect(words.maxX <= button.minX, "\(size.rawValue): not side by side, \(words) and \(button)")
        #expect(button.height >= 43.99 && button.width >= 44, "\(size.rawValue): a small target, \(button)")
        let row = 2 * (button.maxY - field.placeOnScreen.midY)
        #expect(row >= 43.9, "\(size.rawValue): the row that starts typing is \(row) high")
        #expect(card.partsOfTheFoot() == [Words.field, Words.button], "\(size.rawValue): VoiceOver finds other parts")
        let line = field.font?.lineHeight ?? 0
        #expect(button.height <= max(44, line * 1.6) + 1, "\(size.rawValue): more than one line, \(button)")
        #expect(button.height > line, "\(size.rawValue): Send Back's words are smaller than the field's, \(button)")
        let isHeldBack = try card.hasALowRoom(over: keyboard) && size > .accessibilityExtraLarge
        let drawn = isHeldBack ? UIContentSizeCategory.accessibilityExtraLarge : size
        let asked = UIFont.preferredFont(
          forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: drawn))
        #expect(abs(line - asked.lineHeight) < 0.5, "\(size.rawValue): drawn \(line) high, not \(asked.lineHeight)")
      }
      try await card.write(Words.mine)
      await card.settle()
      let hasSettled = await card.app.window.becomes(within: 3) { card.allowing?.isSettled == true }
      #expect(hasSettled, "it never settles")
      #expect(await card.isEnabled(Words.button) == true)
      try KeyPresses.press(.enter, in: card.app.window.window)
      let isSent = await card.app.window.becomes(within: 1) {
        card.allowing.map { card.app.state.projects.chatAnswer.tap(on: $0.request.id) != nil } != false
      }
      #expect(!isSent, "Return sent the words")
      #expect(card.allowing?.refusalWords == Words.mine)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func uprightAFootThatFitsDoesNotScrollAndLeavesThePlanItsDrag(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    let (plan, foot) = try (#require(card.planScroll), #require(card.foot))
    let room = foot.bounds.inset(by: foot.adjustedContentInset).height
    #expect(foot.contentSize.height <= room + 0.5, "\(foot.contentSize.height) in \(room)")
    #expect(!foot.alwaysBounceVertical, "it bounces")
    let (above, below) = (plan.placeOnScreen, foot.placeOnScreen)
    #expect(above.maxY <= below.minY + 1, "the plan ends at \(above.maxY), the foot begins at \(below.minY)")
    let window = card.app.window.window
    for height in [above.minY + 4, above.midY, above.maxY - 4] {
      let point = window.convert(CGPoint(x: above.midX, y: height), from: nil)
      let views = sequence(first: window.hitTest(point, with: nil), next: { $0?.superview }).compactMap(\.self)
      #expect(views.contains(plan) && !views.contains(foot), "a drag at \(height) isn't the plan's")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func uprightNothingButTheFingerMovesThePlan(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    let plan = try #require(card.planScroll)
    plan.contentOffset.y = 120
    try #require(await card.app.window.becomes { plan.contentOffset.y == 120 })
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    try await card.hearsTheMac()
    let read = { plan.contentOffset.y + plan.adjustedContentInset.top }
    let hasMoved = await card.app.window.becomes(within: 1) { abs(read() - 120) > 0.5 }
    #expect(!hasMoved, "the plan moved from 120 to \(read())")
  }

  @Test(
    .timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func onAPhoneOnItsSideTheReasonIsReachedWithoutPuttingTheKeyboardAway(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    try await card.onItsSide {
      let field = try await card.ownWords()
      let keyboard = try ScreenKeyboard()
      try #require(field.becomeFirstResponder())
      let screen = card.app.window.window.bounds.height
      let isTyping = await card.app.window.becomes { keyboard.top < screen - 100 }
      try #require(isTyping, "no keyboard is on the screen")
      try await card.write(String(repeating: "a", count: 4_001))
      try #require(await card.reader.finds(Words.tooLong) != nil, "\(card.reader.labels.suffix(6))")
      let isWhole = await card.app.window.becomes(within: 3) { card.footIsWhole(field, over: keyboard) }
      #expect(isWhole, "\(card.footPlaces(field, over: keyboard))")
      let button = try #require(card.reader.element(Words.button))
      #expect(button.accessibilityTraits.contains(.notEnabled))
      #expect(button.accessibilityHint == Words.tooLong, "VoiceOver says \(button.accessibilityHint ?? "nothing")")
      card.scrollsTheFootToItsEnd()
      let isReached = await card.app.window.becomes(within: 3) {
        card.frame(Words.tooLong).map { $0.maxY <= keyboard.top + 1 && $0.maxY > keyboard.top - 60 } == true
      }
      let reason = String(describing: card.frame(Words.tooLong))
      #expect(isReached, "the reason stands at \(reason), the keyboard at \(keyboard.top)")
      #expect(field.isFirstResponder && keyboard.top < screen - 100, "scrolling put the keyboard away")
      #expect(card.allowing?.view != nil, "the card no longer counts as seen")
      let end = try #require(card.foot).contentOffset.y
      try await card.hearsTheMac()
      let hasMoved = await card.app.window.becomes(within: 1) { card.foot?.contentOffset.y != end }
      #expect(!hasMoved, "the foot moved from \(end) to \(card.foot?.contentOffset.y ?? -1)")
      field.insertText("b")
      let isBack = await card.app.window.becomes(within: 3) { card.footIsWhole(field, over: keyboard) }
      #expect(isBack, "the line being typed is out of sight: \(card.footPlaces(field, over: keyboard))")
      field.resignFirstResponder()
      let isSaid = await card.app.window.becomes(within: 3) { card.isInSight(Words.tooLong, over: keyboard) }
      let place = String(describing: card.frame(Words.tooLong))
      #expect(isSaid, "without the keyboard it stands at \(place): \(card.footPlaces(field, over: keyboard))")
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: StandingStatus.allCases)
  func onAPhoneOnItsSideTheStatusLineIsAwayWhileThePlansFieldHasTheKeyboardAndComesBackAsItIsThen(
    _ status: StandingStatus
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, .large, status == .ofClaude ? .busy : .idle)
    if status == .notLive { card.app.mac.end() }
    try #require(await card.shows(status.first), "\(card.reader.labels.suffix(8))")
    try await card.onItsSide {
      let field = try await card.ownWords()
      let keyboard = try ScreenKeyboard()
      try #require(field.becomeFirstResponder())
      let screen = card.app.window.window.bounds.height
      try #require(await card.app.window.becomes { keyboard.top < screen - 100 }, "no keyboard is on the screen")
      try await card.write(Words.mine)
      for text in [status.first, status.last] {
        if text == status.last { try await card.changes(status) }
        try #require(card.status == text, "\(card.status ?? "no status")")
        let isWhole = await card.app.window.becomes(within: 3) {
          !card.says(text) && card.footIsWhole(field, over: keyboard)
        }
        let line = card.says(text) ? "\(text) is on the screen, " : ""
        #expect(isWhole, "\(line)\(card.footPlaces(field, over: keyboard))")
      }
      #expect(!card.says("Message"), "the message box is there")
      await card.settle()
      let hasSettled = await card.app.window.becomes(within: 3) { card.allowing?.isSettled == true }
      #expect(hasSettled, "it never settles")
      #expect(await card.isEnabled(Words.button) == true)
      #expect(field.isFirstResponder, "the status took the keyboard away")
      field.resignFirstResponder()
      #expect(await card.shows(status.last), "\(card.reader.labels.suffix(8))")
      #expect(!card.says(status.first), "\(card.reader.labels.suffix(8))")
    }
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
  func onAPhoneOnItsSideATapWhileTheMacIsntConnectedEndsInWordsInSight() async throws {
    let nothing = "Nothing was done on the Mac. Kage couldn't reach the Mac."
    let card = try await ShownCard.withAPlan(PlanSamples.long)
    card.app.mac.end()
    try #require(await card.shows("Not live."), "\(card.reader.labels.suffix(8))")
    try await card.onItsSide {
      let field = try await card.ownWords()
      let keyboard = try ScreenKeyboard()
      try #require(field.becomeFirstResponder())
      let screen = card.app.window.window.bounds.height
      try #require(await card.app.window.becomes { keyboard.top < screen - 100 }, "no keyboard is on the screen")
      try await card.write(Words.mine)
      await card.settle()
      try await card.chat.tap(Words.button)
      try #require(await card.app.window.becomes { card.app.typing.connection?.stage == .opening })
      card.app.typing.refuse(KageSSHError.unreachable)
      let isSaid = await card.app.window.becomes { card.isInSight(nothing, over: keyboard) }
      #expect(isSaid, "\(String(describing: card.frame(nothing))): \(card.footPlaces(field, over: keyboard))")
      #expect(!card.says("Sent to Claude") && card.app.typing.answered.isEmpty)
      #expect(card.allowing?.refusalWords == Words.mine)
    }
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
  func onAPhoneOnItsSideTheMessageBoxIsAwayWhileThePlansFieldHasTheKeyboardAndComesBackAsItWas() async throws {
    let (draft, reason) = ("Yes, do it", "Not sent: Claude is waiting")
    let card = try await ShownCard.withAPlan()
    try await card.chat.write(draft)
    try await card.chat.tap("Send")
    try #require(await card.chat.goesOut())
    try card.chat.answer(.notTyped(.waiting))
    try #require(await card.reader.finds { $0.hasPrefix(reason) } != nil, "\(card.reader.labels)")
    let box = try await card.chat.box()
    try #require(await card.app.window.becomes { box.text == draft })
    let field = try await card.ownWords()
    try #require(field.becomeFirstResponder())
    #expect(await !card.app.window.becomes(within: 1) { card.messageBox(reason).count != 2 }, "it is away upright")
    try await card.onItsSide {
      try #require(field.isFirstResponder, "turning the phone took the keyboard away")
      let isAway = await card.app.window.becomes { card.messageBox(reason).isEmpty }
      #expect(isAway, "\(card.reader.labels)")
      #expect(box.window != nil, "what covers the chat goes unnoticed")
      try KeyPresses.press(.letterV, in: card.app.window.window)
      #expect(await card.app.window.becomes { card.allowing?.refusalWords == "V" }, "\(field.text ?? "")")
      try KeyPresses.press(.enter, holding: .command, in: card.app.window.window)
      try KeyPresses.press(.tab, in: card.app.window.window)
      try KeyPresses.press(.letterV, in: card.app.window.window)
      let isTouched = await card.app.window.becomes(within: 1) { box.text != draft || card.app.typing.runsInFlight > 0 }
      #expect(!isTouched, "the message box took a key: \(box.text ?? "")")
      #expect(!box.isFirstResponder)
      field.resignFirstResponder()
      let isBack = await card.app.window.becomes { card.messageBox(reason).count == 2 }
      #expect(isBack, "\(card.reader.labels)")
      #expect(box.window != nil && box.text == draft && box.bounds.height >= 30, "\(box.bounds)")
      #expect(card.app.state.projects.drafts.values.first == draft)
      try #require(field.becomeFirstResponder())
      try #require(await card.app.window.becomes { card.messageBox(reason).isEmpty })
      card.app.mac.list(ClaudeRequestList(requests: []))
      #expect(await card.app.window.becomes { card.messageBox(reason).count == 2 }, "\(card.reader.labels)")
    }
    #expect(await card.app.window.becomes { card.messageBox(reason).count == 2 }, "\(card.reader.labels)")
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

extension ShownCard {
  /// Turns the phone on its side, and upright again whatever happens.
  fileprivate func onItsSide(_ body: () async throws -> Void) async throws {
    try await turn(to: .landscapeRight)
    do {
      try await body()
    } catch {
      try await turn(to: .portrait)
      throw error
    }
    try await turn(to: .portrait)
  }

  /// UIKit refuses for a moment after another window was shown, so it is asked until the phone turns.
  private func turn(to orientation: UIInterfaceOrientationMask) async throws {
    let scene = try #require(app.window.window.windowScene)
    var (hasTurned, problem) = (false, "no reason")
    for _ in 0..<15 where !hasTurned {
      scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { problem = "\($0)" }
      hasTurned = await app.window.becomes(within: 1) {
        let screen = scene.effectiveGeometry.coordinateSpace.bounds
        return (screen.width > screen.height) == (orientation != .portrait)
      }
    }
    try #require(hasTurned, "the phone didn't turn: \(problem)")
    try fillsTheScreen()
    await passes()
  }

  /// What VoiceOver finds of the message box: its field, and why its last message came back.
  fileprivate func messageBox(_ reason: String) -> [String] {
    reader.labels.filter { $0 == "Message" || $0.hasPrefix(reason) }
  }

  /// What the chat has to say under its messages, drawn or not.
  fileprivate var status: String? {
    let tab = ProjectsFeature.OpenTab(mac: app.paired.id, tab: MacSnapshot.firstTab)
    return app.connection.flatMap { ChatContent($0, in: app.state.projects, tab).status?.text }
  }

  fileprivate func says(_ text: String) -> Bool { reader.labels.contains { $0.contains(text) } }

  fileprivate func changes(_ status: StandingStatus) async throws {
    switch status {
    case .ofClaude:
      for _ in 0..<3 where app.mac.asksInFlight == 0 { await app.clock.advance(by: ConnectionPulse.interval) }
      try #require(await app.window.becomes { app.mac.asksInFlight == 1 })
      app.mac.answer(.success(MacSnapshot.withPlans(.error).answer))
    case .notLive:
      for _ in 0..<10 where app.mac.stage != .opening { await app.clock.advance(by: .seconds(1)) }
      try #require(app.mac.stage == .opening, "the app doesn't try again")
      app.mac.refuse(KageSSHError.keyUnusable)
    }
    try #require(await app.window.becomes { self.status == status.last }, "\(self.status ?? "no status")")
  }

  /// The foot's own scroll view, not the field's.
  fileprivate var foot: UIScrollView? { cardScrolls.dropFirst().first }

  /// What the plan scrolls in, above the foot.
  fileprivate var planScroll: UIScrollView? { cardScrolls.first }

  private var cardScrolls: [UIScrollView] {
    app.window.window.all(UIScrollView.self).filter { !($0 is UICollectionView) && !($0 is UITextView) }
  }

  /// Everything VoiceOver finds in the foot from the field on, also what has no label. The plan goes on behind it.
  fileprivate func partsOfTheFoot() -> [String] {
    guard let foot else { return [] }
    let place = foot.placeOnScreen.inset(by: foot.adjustedContentInset)
    return AccessibilityClient.elements(in: app.window.window)
      .filter { place.contains(CGPoint(x: $0.accessibilityFrame.midX, y: $0.accessibilityFrame.midY)) }
      .map { $0.accessibilityLabel ?? "without a label" }
      .drop { $0 != Words.field }
      .map(\.self)
  }

  /// A list with another plan behind this one, and a snapshot.
  fileprivate func hearsTheMac() async throws {
    try await list([PlanSamples.request(1, PlanSamples.long), PlanSamples.request(2)])
    for _ in 0..<3 where app.mac.asksInFlight == 0 { await app.clock.advance(by: ConnectionPulse.interval) }
    try #require(await app.window.becomes { app.mac.asksInFlight == 1 })
    app.mac.answer(.success(MacSnapshot.withPlans(.awaitingInput).answer))
    await passes()
  }

  /// As a finger would.
  fileprivate func scrollsTheFootToItsEnd() {
    guard let foot else { return }
    let end = foot.contentSize.height + foot.adjustedContentInset.bottom - foot.bounds.height
    foot.contentOffset.y = max(end, -foot.adjustedContentInset.top)
  }

  fileprivate func isInSight(_ label: String, over keyboard: ScreenKeyboard) -> Bool {
    guard let bar = try? barBottom(), let part = frame(label) else { return false }
    let up = keyboard.isUp ? keyboard.top : .infinity
    let end = min(up, frame("Message")?.minY ?? .infinity, app.window.window.bounds.maxY)
    return part.minY >= bar - 1 && part.maxY <= end + 1
  }

  fileprivate func footIsWhole(_ field: UITextView, over keyboard: ScreenKeyboard) -> Bool {
    guard let bar = try? barBottom(), let line = field.font?.lineHeight, field.bounds.height >= line - 1 else {
      return false
    }
    let end = min(keyboard.top, frame("Message")?.minY ?? .infinity)
    return [field.placeOnScreen, frame(Words.button)].allSatisfy { part in
      part.map { $0.minY >= bar - 1 && $0.maxY <= end + 1 } == true
    }
  }

  /// Less than the largest texts need between the bar and the keyboard.
  fileprivate func hasALowRoom(over keyboard: ScreenKeyboard) throws -> Bool {
    try keyboard.top - barBottom() < ChatAnswerRoom.roomForTheLargestTexts
  }

  fileprivate func footPlaces(_ field: UITextView, over keyboard: ScreenKeyboard) -> String {
    let places: [(String, CGRect?)] = [
      (Words.field, field.placeOnScreen), (Words.button, frame(Words.button)), ("Message", frame("Message")),
    ]
    let parts = places.map { label, place in
      place.map { "\(label) \($0.minY.rounded()) to \($0.maxY.rounded())" } ?? "\(label) nowhere"
    }
    let line = (field.font?.lineHeight ?? 0).rounded()
    let bar = (try? barBottom()) ?? -1
    let ends = "bar ends \(bar), keyboard begins \(keyboard.top)"
    return "\(parts.joined(separator: ", ")), \(ends), a line is \(line), the field \(field.bounds.height)"
  }
}

extension UIView {
  fileprivate var placeOnScreen: CGRect { convert(bounds, to: nil) }
}

extension UIContentSizeCategory {
  fileprivate static let allSizes = DynamicTypeSize.allCases.map(UIContentSizeCategory.init)
}
