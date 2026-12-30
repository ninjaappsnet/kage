import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

private let unshown = "Some lines above weren't on the screen yet. Scroll up through them, then back down."

/// Allow Once is off until every line of a card was shown, however the card was moved.
@MainActor
@Suite(.serialized)
struct ChatShownLinesTests {
  private nonisolated static let decided: [LongCard] = [.command, .change]

  private nonisolated static func isPhone() async -> Bool { await UIDevice.current.userInterfaceIdiom == .phone }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func aJumpPastLinesLeavesAllowOnceOffAndTheCardSaysWhy(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    #expect(!card.says(unshown), "the words are there at the first line")
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(!card.isOn(kind.lastButton), "it can be allowed after a jump past its lines")
    let buttons = kind == .approvablePlan ? [kind.lastButton] : ["Don't Allow", kind.lastButton]
    #expect(kind == .approvablePlan || card.isOn("Don't Allow"))
    let words = try #require(card.frame(unshown), "\(card.reader.labels.suffix(6))")
    let ends = try buttons.map { try #require(card.frame($0)).maxY }
    #expect(ends.allSatisfy { words.minY >= $0 }, "the words at \(words), the buttons end at \(ends)")
    #expect(try words.maxY <= card.seen().maxY + 1, "the words \(words) end below \(card.places)")
    #expect(card.reader.element(kind.lastButton)?.accessibilityHint == unshown)
  }

  /// While the app holds the card the keyboard doesn't move it. Without that it goes to the field, and one screen on is
  /// its end.
  @Test(.timeLimit(.minutes(2)), arguments: decided)
  func theMessageBoxHandingTheKeyboardOverTurnsAllowOnceOnForNobody(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let keyboard = try await card.takesTheKeyboard(card.chat.box(), .onTheScreen)
    defer { withExtendedLifetime(keyboard) {} }
    let field = try card.fieldForARefusal()
    let hasTheKeyboard = field.becomeFirstResponder()
    try #require(hasTheKeyboard)
    _ = await card.app.window.becomes(within: 2) { false }
    try #require(field.isFirstResponder && keyboard.isUp, "the keyboard didn't come for the field")
    await card.rests()
    try await card.staysOffOneScreenOn()
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: decided)
  func shiftTabAndTheTabMenuTurnAllowOnceOnForNobody(_ kind: LongCard) async throws {
    try await HardwareKeyboard.with(true) {
      let card = try await ShownCard.long(kind)
      let keyboard = try ScreenKeyboard()
      defer { withExtendedLifetime(keyboard) {} }
      let box = try await card.chat.box()
      let field = try card.fieldForARefusal()
      let hasTheKeyboard = box.becomeFirstResponder()
      try #require(hasTheKeyboard)
      _ = await card.app.window.becomes(within: 1) { false }
      try KeyPresses.press(.tab, holding: .shift, in: card.app.window.window)
      try #require(await card.app.window.becomes { field.isFirstResponder }, "the field has no keyboard")
      await card.rests()
      try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
      _ = await card.app.window.becomes(within: 0.5) { false }
      card.closesTheTabsMenu()
      _ = await card.app.window.becomes(within: 2) { false }
      try #require(keyboard.isUp, "the keyboard didn't come on the screen")
      await card.rests()
      try await card.staysOffOneScreenOn()
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func readingTheLinesAfterAJumpTurnsAllowOnceOnAndTheWordsGo(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try card.scrollToTheEnd()
    await card.rests()
    try #require(await card.app.window.becomes { card.says(unshown) }, "\(card.reader.labels.suffix(6))")
    try card.scroll(by: -card.seen().height * 3)
    await card.rests()
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(!card.isOn(kind.lastButton) && card.says(unshown), "a part of the lines is enough")
    let height = card.scrolling?.contentSize.height
    try await card.readsDown()
    #expect(!card.says(unshown), "the words stay after the last line was shown")
    await card.settlesAgain()
    #expect(card.isOn(kind.lastButton), "\(card.allowPlaces)")
    #expect(card.scrolling?.contentSize.height == height || !card.says(unshown))
  }

  /// Of a real press of the key, whose way ends at the first line the jump passed.
  @Test(.timeLimit(.minutes(2)), arguments: decided)
  func afterAJumpAndBackAtTheTopEndGoesNoFurtherThanTheFirstLineThatWasNotShown(_ kind: LongCard) async throws {
    try await HardwareKeyboard.with(true) {
      let card = try await ShownCard.showing(kind.request, of: LongCard.count) { try await $0.windowSettles() }
      let shown = try await card.linesReadBeforeTheKeyboard()
      let unshown = try #require((1...LongCard.count).first { !shown.contains($0) })
      try card.scrollToTheEnd()
      await card.rests()
      await card.settlesAgain()
      let keyboard = try await card.takesTheKeyboard(card.fieldForARefusal(), .away)
      defer { withExtendedLifetime(keyboard) {} }
      try card.scrollToTheTop()
      await card.rests()
      let top = try card.offset()
      try KeyPresses.press(.keyboardEnd, in: card.app.window.window)
      try #require(await card.app.window.becomes { (try? card.offset()) != top }, "End doesn't move the card")
      await card.rests()
      let first = try card.linesInSight().first
      let place =
        "\(card.places), \(card.lines?.rows.map { "\($0.span.top)-\($0.span.bottom) \($0.row.isShown)" } ?? [])"
      #expect(first <= unshown, "line \(unshown) wasn't shown, End went to \(first): \(place)")
      #expect(!card.isOn("Allow Once"))
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func whoeverReadsDownByFingerNeverMeetsTheWords(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    var met = 0
    try await card.withAFinger {
      await card.frames(3)
      for _ in 0..<200 where !card.isAtItsEnd {
        try card.scroll(by: card.seen().height * 0.8)
        for _ in 0..<3 {
          await card.frames(1)
          if card.says(unshown) { met += 1 }
        }
      }
    }
    await card.rests()
    if card.says(unshown) { met += 1 }
    #expect(met == 0, "the words came in \(met) looks")
    await card.settlesAgain()
    #expect(card.isOn(kind.lastButton), "\(card.allowPlaces)")
  }

  /// The time of the card stands still, so it never rests.
  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func aScrollWithoutAFingerAndWithoutARestShowsNothing(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let lines = try #require(card.lines)
    let (clock, now) = (lines.clock, lines.clock())
    lines.clock = { now }
    for _ in 0..<200 where !card.isAtItsEnd {
      try card.scroll(by: card.seen().height * 0.5)
      await card.frames(2)
    }
    lines.clock = clock
    await card.rests()
    await card.settlesAgain()
    #expect(card.isAtItsEnd && !card.isOn(kind.lastButton), "\(card.allowPlaces)")
    #expect(card.says(unshown), "\(card.reader.labels.suffix(6))")
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func whatTheSystemScrollsPastUnderAFingerIsNotShown(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let scroll = try #require(card.scrolling)
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    var isUnderWay = 0
    try await card.withAFinger {
      scroll.setContentOffset(CGPoint(x: 0, y: end), animated: true)
      _ = await card.app.window.becomes {
        if scroll.isScrollAnimating { isUnderWay += 1 }
        return card.isAtItsEnd && !scroll.isScrollAnimating
      }
    }
    try #require(isUnderWay > 2 && card.isAtItsEnd, "the system's scroll was seen in \(isUnderWay) frames")
    await card.rests()
    await card.settlesAgain()
    #expect(!card.isOn(kind.lastButton), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func theNextCardStartsWithNothingShown(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.readsDown()
    await card.settlesAgain()
    try #require(card.isOn(kind.lastButton), "\(card.allowPlaces)")
    let next = kind.request(2)
    card.app.mac.list(ClaudeRequestList(requests: [next]))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(6))")
    try await card.chat.tap("Done")
    try #require(await card.app.window.becomes { card.allowing?.request.id == next.id && card.allowing?.view != nil })
    await card.rests()
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(card.isAtItsEnd && !card.isOn(kind.lastButton), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: ShortCard.allCases)
  func aCardWhollyInSightTurnsAllowOnceOnAndNeverShowsTheWords(_ kind: ShortCard) async throws {
    let card = try await ShownCard(answering: .withPlans())
    try card.fillsTheScreen()
    try await card.list([kind.request])
    try #require(await card.app.window.becomes { card.scrolling != nil })
    var room: CGFloat = 0
    let came = await card.app.window.becomes(within: 1) {
      room = max(room, card.roomBelowTheButtons ?? 0)
      return card.says(unshown)
    }
    #expect(!came && room > 0 && room < ShownCard.roomForTheWords, "the words came: \(came), room for them: \(room)")
    await card.settlesAgain()
    #expect(card.isOn("Allow Once"), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: LongCard.allowed)
  func whatWasShownStaysShownThroughATurnAndAnotherTextSize(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.readsDown()
    await card.settlesAgain()
    try #require(card.isOn(kind.lastButton), "\(card.allowPlaces)")
    card.use(.extraExtraExtraLarge)
    await card.rests()
    try await card.onItsSide {
      try card.scrollToTheTop()
      await card.rests()
      try card.scrollToTheEnd()
      await card.rests()
      await card.settlesAgain()
      #expect(card.isOn(kind.lastButton) && !card.says(unshown), "\(card.allowPlaces)")
    }
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: LongCard.allowed)
  func aTurnInTheMiddleOfReadingLosesNothingAndGivesNothing(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.withAFinger {
      await card.frames(3)
      for _ in 0..<5 {
        try card.scroll(by: card.seen().height * 0.8)
        await card.frames(2)
      }
    }
    await card.rests()
    try await card.onItsSide {
      await card.rests()
      try await card.withAFinger {
        for _ in 0..<200 where !card.isAtItsEnd {
          try card.scroll(by: card.seen().height * 0.8)
          await card.frames(2)
        }
      }
      await card.rests()
      await card.settlesAgain()
      #expect(card.isOn(kind.lastButton), "\(card.allowPlaces)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func whatPassesUnderAMenuIsNotShown() async throws {
    let card = try await ShownCard.long(.command)
    try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
    try await card.withAFinger {
      for _ in 0..<200 where !card.isAtItsEnd {
        try card.scroll(by: card.seen().height * 0.8)
        await card.frames(2)
      }
    }
    card.closesTheTabsMenu()
    await card.rests()
    await card.settlesAgain()
    #expect(card.isAtItsEnd && !card.isOn("Allow Once"), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func oneLineOf5000CharactersIsShownByItsParts(_ size: UIContentSizeCategory) async throws {
    let line = String((1...1_000).map { String(format: "%04d ", $0) }.joined().prefix(5_000))
    let card = try await ShownCard(answering: .withPlans())
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([AllowSamples.request(1, ClaudeCommand(text: line, folder: "/p"))])
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    await card.rests()
    let isTaller = !card.isAtItsEnd
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(isTaller && !card.isOn("Allow Once"), "\(card.allowPlaces)")
    try await card.readsDown()
    await card.settlesAgain()
    let allow = try #require(card.frame("Allow Once"))
    if try !card.seen().insetBy(dx: 0, dy: -1).contains(allow) {
      try card.scroll(by: allow.maxY - card.seen().maxY)
      await card.settlesAgain()
    }
    #expect(card.isOn("Allow Once"), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: LongCard.allowed)
  func atTheLargestTextOnItsSideTheEndOfACardThatWasReadShowsAllowOnceWhole(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind, .accessibilityExtraExtraExtraLarge)
    try await card.onItsSide {
      try await card.readsDown()
      await card.rests()
      await card.settlesAgain()
      let button = "\(kind.lastButton) \(String(describing: card.frame(kind.lastButton)))"
      #expect(card.isAtItsEnd && card.isOn(kind.lastButton), "\(button); \(card.allowPlaces)")
    }
  }

  /// The place for the words goes when it is out of sight, here with the row being typed half in sight above it.
  @Test(.timeLimit(.minutes(2)), arguments: decided)
  func onceEveryLineWasShownTheCardStaysWhereThePersonPutsIt(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.readsDownWithTheLastLinesAndThePlaceTogether()
    await card.rests()
    await card.settlesAgain()
    try #require(card.isOn("Allow Once"), "a line wasn't shown: \(card.allowPlaces)")
    let room = try #require(card.roomBelowTheButtons)
    try #require(room >= ShownCard.roomForTheWords, "no place for the words is there: \(room)")
    let height = try #require(card.scrolling).contentSize.height
    let field = try card.fieldForARefusal()
    let keyboard = try await card.takesTheKeyboard(field, .away)
    defer { withExtendedLifetime(keyboard) {} }
    let row = try #require(field.selectedTextRange).end
    let place = field.convert(field.caretRect(for: row), to: nil).midY
    try await card.staysPut { try card.scroll(by: place - card.seen().maxY) }
    let after = try #require(card.scrolling).contentSize.height
    #expect(after < height - 1, "the place for the words is still there: \(height), then \(after)")
    try await card.staysPut { try card.scrollToTheEnd() }
    try await card.staysPut { try card.scroll(by: -card.seen().height * 0.8) }
    try await card.staysPut { try card.scrollToTheEnd() }
    #expect(card.isAtItsEnd && card.isOn("Allow Once"), "\(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: decided)
  func theButtonsAndTheCardStandStillWhenTheWordsComeAndGo(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let height = try #require(card.scrolling).contentSize.height
    let lines = try #require(card.lines)
    let clock = lines.clock
    let now = clock()
    lines.clock = { now }
    try card.scrollToTheEnd()
    await card.frames(5)
    try #require(!card.says(unshown), "the words come before the card stood still")
    let before = try #require(card.frame("Allow Once"))
    lines.clock = clock
    try #require(await card.app.window.becomes { card.says(unshown) }, "\(card.reader.labels.suffix(6))")
    #expect(card.frame("Allow Once") == before && card.isAtItsEnd, "\(before), then \(card.allowPlaces)")
    #expect(card.scrolling?.contentSize.height == height, "the words had no place: \(height)")
    let field = try #require(card.app.window.window.all(UITextView.self).first { !($0 is ComposeTextView) })
    let keyboard = try await card.takesTheKeyboard(field, .away)
    defer { withExtendedLifetime(keyboard) {} }
    field.insertText("No")
    #expect(await card.app.window.becomes { !card.says(unshown) }, "words for a refusal are another reason")
    field.selectAll(nil)
    field.deleteBackward()
    #expect(await card.app.window.becomes { card.says(unshown) })
  }

  @Test(.timeLimit(.minutes(2)))
  func aPlansSendBackIsNotHeldForUnshownLines() async throws {
    let card = try await ShownCard.long(.plan)
    try card.scrollToTheEnd()
    await card.rests()
    card.app.send(.projects(.chatAnswer(.refusalWordsChanged("Leave the second step out."))))
    await card.settlesAgain()
    #expect(card.isAtItsEnd && card.isOn("Send Back"), "\(card.places)")
    #expect(!card.says(unshown))
  }

  @Test(.timeLimit(.minutes(2)))
  func aQuestionsSendIsNotHeldForUnshownLines() async throws {
    let card = try await ShownCard.long(.questions)
    let questions = try #require(card.allowing).request.questions
    try card.scrollToTheEnd()
    await card.rests()
    for (index, question) in questions.enumerated() {
      card.app.send(.projects(.chatAnswer(.optionTapped(question: index, label: question.options[0].label))))
    }
    await card.rests()
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(card.isAtItsEnd && card.isOn("Send to Claude"), "\(card.places)")
    #expect(!card.says(unshown))
  }

  /// The view that showed every line is gone with its card's place, so an allowance needs them shown once more.
  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func sendAgainOfAnAllowanceWaitsForEveryLineInANewViewOfTheCard(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.readsDown()
    await card.settlesAgain()
    try await card.losesTheReply(to: kind.lastButton)
    try await card.isDrawnAnew()
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(!card.isOn("Send Again"), "an allowance can go again past lines that weren't shown")
    let words = try #require(card.frame(unshown), "\(card.reader.labels.suffix(6))")
    let button = try #require(card.frame("Send Again"))
    #expect(words.minY >= button.maxY, "the words at \(words), the button at \(button)")
    #expect(card.reader.element("Send Again")?.accessibilityHint == unshown)
    try await card.readsDown()
    await card.settlesAgain()
    #expect(card.isOn("Send Again"), "\(card.reader.labels.suffix(6))")
    #expect(!card.says(unshown))
  }

  @Test(.timeLimit(.minutes(2)), arguments: decided)
  func sendAgainOfARefusalIsNotHeldForUnshownLines(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    try await card.losesTheReply(to: "Don't Allow")
    try await card.isDrawnAnew()
    try card.scrollToTheEnd()
    await card.rests()
    await card.settlesAgain()
    #expect(card.isAtItsEnd && card.isOn("Send Again"), "\(card.reader.labels.suffix(6))")
    #expect(!card.says(unshown))
  }

  /// Kage's own words: a title, and the name above each of a command's fields or a change's path.
  @Test(
    .timeLimit(.minutes(2)), arguments: ShortCard.allCases, [UIContentSizeCategory.large, .accessibilityLarge])
  func everythingFromClaudeOrTheFileIsARowOfTheSet(_ kind: ShortCard, _ size: UIContentSizeCategory) async throws {
    let outside = try await ShownCard.textsOutsideTheRows(of: kind.request, size)
    #expect(outside.count == kind.namesOfKage, "\(outside) stand outside the rows")
  }

  /// Which lines stay, and which differ only in spaces or tabs.
  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityLarge])
  func theSentencesBetweenTheLinesOfAChangeAreRowsOfTheSet(_ size: UIContentSizeCategory) async throws {
    for change in [ChangeSamples.renumbered, ChangeSamples.realMarks] {
      let sentences = DrawnChange(change).parts.filter { if case .sentence = $0 { true } else { false } }
      try #require(!sentences.isEmpty)
      let outside = try await ShownCard.textsOutsideTheRows(of: ChangeSamples.request(1, change), size)
      #expect(outside.count == ShortCard.change.namesOfKage, "\(outside) stand outside the rows, \(sentences)")
    }
  }

  /// A finger rests on a card that jumped to its end, and the card didn't stand still for its tenth of a second yet.
  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func theWordsWaitUntilTheCardStoodStillAlsoUnderAFinger(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let lines = try #require(card.lines)
    let (clock, now) = (lines.clock, lines.clock())
    lines.clock = { now }
    try card.scrollToTheEnd()
    try await card.withAFinger {
      await card.frames(8)
      #expect(card.isAtItsEnd && !card.says(unshown), "the words come before the card stood still")
    }
    lines.clock = clock
    #expect(await card.app.window.becomes { card.says(unshown) }, "\(card.reader.labels.suffix(6))")
  }

  /// At the smallest text the whole row is lower than the half that was shown at the largest.
  @Test(.timeLimit(.minutes(2)))
  func aRowShownInPartBeginsAgainWhenItsHeightChanges() async throws {
    let card = try await ShownCard.long(.command, .accessibilityExtraExtraExtraLarge)
    let content = try #require(card.app.window.first(CardLinesView.Content.self))
    let rows = try #require(content.lines).rows
    let (row, large) = rows[rows.count * 2 / 3]
    func bringsIntoSight(upTo place: CGFloat) async throws {
      try card.scroll(by: content.convert(CGPoint(x: 0, y: place), to: nil).y - card.seen().maxY)
      await card.rests()
    }
    let half = (large.bottom - large.top) / 2
    try await bringsIntoSight(upTo: large.top + half)
    try card.scrollToTheTop()
    card.use(.extraSmall)
    await card.rests()
    let small = try #require(row.span)
    try #require(half > small.bottom - small.top && !row.isShown, "\(large), then \(small)")
    try await bringsIntoSight(upTo: small.top + 6)
    #expect(!row.isShown, "6 points of \(small) are enough")
    try await bringsIntoSight(upTo: small.bottom)
    #expect(row.isShown, "\(small) is in sight, \(card.places)")
  }
}

/// A card that is wholly in sight, with every kind of thing it can draw.
nonisolated enum ShortCard: CaseIterable {
  case command
  case change

  @MainActor var request: ClaudeRequest {
    switch self {
    case .command: AllowSamples.request(1, AllowSamples.short)
    case .change: ChangeSamples.request(1, ChangeSamples.short)
    }
  }

  @MainActor var namesOfKage: Int {
    switch self {
    case .command: 2 + ChatAllowWords.facts(of: AllowSamples.short).count
    case .change: 3
    }
  }
}

extension ShownCard {
  /// The texts above the field for own words that stand in no row of the card.
  fileprivate static func textsOutsideTheRows(
    of request: ClaudeRequest, _ size: UIContentSizeCategory
  ) async throws -> [CGRect] {
    let card = try await ShownCard(answering: .withPlans())
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([request])
    try #require(await card.app.window.becomes { card.allowing != nil })
    let drawn = try await card.watched()
    card.app.window.window.rootViewController?.view.setNeedsLayout()
    await card.rests()
    let content = try #require(card.app.window.first(CardLinesView.Content.self))
    let rows = try #require(content.lines).rows.map(\.span)
    let field = try #require(card.fields.first)
    let end = field.convert(field.bounds, to: content).minY
    let texts = drawn.all.compactMap { text -> CGRect? in
      guard let first = text.rows.first else { return nil }
      let whole = text.rows.dropFirst().reduce(first) { $0.union($1) }
      return content.convert(drawn.inWindow(whole), from: nil)
    }
    return texts.filter { text in
      text.maxY < end && !rows.contains { $0.top <= text.midY && $0.bottom >= text.midY }
    }
  }

  fileprivate func says(_ words: String) -> Bool { reader.labels.contains(words) }

  /// What the least the words need would add to the card's own edge of 12 points.
  fileprivate static let roomForTheWords = 12 + UIFont.preferredFont(forTextStyle: .caption1).lineHeight

  /// From the lower edge of Allow Once to the end of the card.
  fileprivate var roomBelowTheButtons: CGFloat? {
    guard let scroll = scrolling, let seen = try? seen(), let button = frame("Allow Once") else { return nil }
    let top = seen.minY - scroll.adjustedContentInset.top - scroll.contentOffset.y
    return top + scroll.contentSize.height - button.maxY
  }

  fileprivate func fieldForARefusal() throws -> UITextView { try #require(fields.last) }

  fileprivate func readsDownWithTheLastLinesAndThePlaceTogether() async throws {
    let scroll = try #require(scrolling)
    let height = try seen().height
    try await withAFinger {
      await frames(3)
      for _ in 0..<600 {
        let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        let step = try min(height * 0.8, end - height * 0.6 - offset())
        guard step > 1 else { break }
        try self.scroll(by: step)
        await frames(2)
      }
      try scrollToTheEnd()
      await frames(2)
    }
  }

  fileprivate func staysPut(_ moves: () throws -> Void) async throws {
    try moves()
    let place = try offset()
    await rests()
    await settlesAgain()
    let after = try offset()
    #expect(abs(after - place) < 0.5, "put at \(place), then at \(after) by itself")
  }

  fileprivate func losesTheReply(to button: String) async throws {
    try await chat.tap(button)
    try #require(await chat.goesOut())
    app.typing.answerRun(.failure(KageSSHError.closed))
    try #require(await reader.finds("Send Again") != nil, "\(reader.labels.suffix(6))")
  }

  fileprivate func isDrawnAnew() async throws {
    let tab = try #require(app.state.projects.openTab)
    let slot = ChatAnswerSlot(
      projects: app.store.scope(state: \.projects, action: \.projects), tab: tab, onOpenTerminal: {})
    app.window.window.rootViewController = UIHostingController(rootView: slot)
    try #require(await reader.finds("Send Again") != nil, "\(reader.labels.suffix(6))")
    await rests()
  }

  fileprivate func staysOffOneScreenOn() async throws {
    try scroll(by: seen().height)
    await rests()
    await settlesAgain()
    let line = try linesInSight().first
    #expect(!isOn("Allow Once"), "it can be allowed at line \(line)")
  }
}
