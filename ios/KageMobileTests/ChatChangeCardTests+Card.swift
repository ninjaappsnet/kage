import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum DropWords {
  static let dropped = "Allow Once wasn't passed on: the file changed. Answer in the terminal."
  static let unknown = "It isn't known whether the answer arrived. Check the terminal."
}

nonisolated enum LineEnds {
  static let codes = [
    ("\n", "⟨U+000A⟩"), ("\r", "⟨U+000D⟩"), ("\u{2028}", "⟨U+2028⟩"), ("\u{2029}", "⟨U+2029⟩"),
    ("\u{85}", "⟨U+0085⟩"), ("\r\n", "⟨U+000D⟩⟨U+000A⟩"),
  ]

  static func path(with end: String) -> String { "/Users/someone/project/" + end + "README.md" }
}

/// What became of a tap on the card of a change, in the words of its foot.
nonisolated enum ChangeEnding: CaseIterable {
  case allowed
  case refused
  case dropped
  case unknown
  case notSent
  case otherFirst
  case onItsWay
  case untouched

  var foot: String {
    switch self {
    case .allowed: "Allow Once sent to Claude."
    case .refused: "Don't Allow sent to Claude."
    case .dropped: DropWords.dropped
    case .unknown: DropWords.unknown
    case .notSent: "Not sent. Claude no longer asks this."
    case .otherFirst: "Another answer was sent first. Claude no longer asks this."
    case .onItsWay: "Sending…"
    case .untouched: "Claude no longer asks this."
    }
  }

  var reply: Result<KageSSHOutput, any Error>? {
    switch self {
    case .allowed, .refused: .success(AnswerSamples.reply(.sent))
    case .dropped: .success(AnswerSamples.reply(.changed))
    case .unknown: .failure(KageSSHError.closed)
    case .notSent: .success(AnswerSamples.reply(.closed))
    case .otherFirst: .success(AnswerSamples.reply(.other))
    case .onItsWay, .untouched: nil
    }
  }
}

extension ShownCard {
  fileprivate func decide(_ ending: ChangeEnding) async throws {
    guard ending != .untouched else { return }
    try await settleWhole()
    try await chat.tap(ending == .refused ? "Don't Allow" : "Allow Once")
    try #require(await chat.goesOut())
    if let reply = ending.reply { app.typing.answerRun(reply) }
    try #require(
      await app.window.becomes { app.state.projects.chatAnswer.taps.last?.says != .sending || ending == .onItsWay })
  }

  fileprivate func close() async throws {
    app.mac.list(ClaudeRequestList(requests: []))
    try #require(await reader.finds("Done") != nil, "\(reader.labels.suffix(10))")
    await passes()
  }

  /// What scrolls besides the messages, the lists, the fields and the card itself.
  fileprivate var scrollsInTheFoot: Int {
    app.window.window.all(UIScrollView.self).filter { !($0 is UICollectionView) && !($0 is UITextView) }.count - 1
  }
}

extension ChatChangeCardTests {
  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theCardShowsItsTitleItsPathItsSentencesAndEveryLine(_ text: UIContentSizeCategory) async throws {
    for change in [ChangeSamples.short, ChangeSamples.realMarks, ChangeSamples.renumbered, ChangeSamples.hiddenPath] {
      let card = try await ShownCard.shown(change, text)
      let drawn = DrawnChange(change)
      #expect(!drawn.parts.isEmpty)
      let sentences = drawn.parts.compactMap { if case .sentence(let words) = $0 { words } else { nil } }
      let missing =
        ([drawn.title, "File, " + drawn.path.words] + drawn.sentences + sentences + drawn.lines.map(\.read))
        .filter { card.reader.element($0) == nil }
      #expect(missing.isEmpty, "not drawn: \(missing), but \(card.reader.labels)")
      let raw = card.reader.labels.filter { $0.unicodeScalars.contains(where: DrawnNothing.names) }
      #expect(raw.isEmpty, "drawn raw: \(raw.map(DrawnNothing.codes))")
      #expect(!(card.reader.labels + card.reader.hints).contains { $0.contains("command") }, "\(card.reader.hints)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func whetherALineGoesOrComesIsDrawnBeforeItWithoutColour(_ text: UIContentSizeCategory) async throws {
    let change = ChangeSamples.edited(
      [[.stays(before: 1, after: 1, "row"), .goes(2, "row"), .comes(2, "row "), .stays(before: 3, after: 3, "row")]],
      (3, 3), [ChangeSamples.stay(1...1, 1...1), ChangeSamples.stay(3...3, 3...3)])
    let card = try await ShownCard.shown(change, text)
    let labels = ["Stays, line 1, row", "Goes, line 2, row", "Comes, line 2, row space"]
    var signs: [ScreenPart] = []
    for (label, isMarked) in zip(labels, [false, true, true]) {
      try #require(await card.reader.finds(label) != nil, "\(card.reader.labels)")
      _ = try await card.pictureAtRest(of: label)
      let row = try #require(card.frame(label))
      let height = text == .large ? row.height - 2 : row.height * 0.4
      let sign = CGRect(x: row.minX + 2, y: row.minY + 1, width: text == .large ? 10 : 24, height: height)
      #expect(try card.hasInk(in: sign) == isMarked, "\(label)")
      signs.append(try card.picture(of: sign))
    }
    #expect(!signs[1].isAlike(signs[2]), "both signs look the same")
  }

  @Test(.timeLimit(.minutes(1)), arguments: LineEnds.codes.indices)
  func theCardDrawsALineEndInThePathAsItsCode(_ index: Int) async throws {
    let (end, code) = LineEnds.codes[index]
    let card = try await ShownCard.shown(
      ChangeSamples.edited([[.comes(1, "one")]], (0, 1), at: LineEnds.path(with: end), kind: .created))
    #expect(card.reader.element("File, " + LineEnds.path(with: code)) != nil, "\(card.reader.labels.prefix(8))")
  }

  /// The same number looks the same in another row of another card, and another number doesn't.
  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theNumberOfEveryLineIsDrawnBeforeIt(_ text: UIContentSizeCategory) async throws {
    var drawn: [[Int: ScreenPart]] = []
    for numbers in [[1, 4, 7], [4, 7, 1]] {
      let rows = numbers.map { ClaudeChange.Row.stays(before: $0, after: $0, "row") }
      let card = try await ShownCard.shown(ChangeSamples.edited([rows + [.comes(9, "new")]], (8, 9)), text)
      var parts: [Int: ScreenPart] = [:]
      for number in numbers {
        let label = "Stays, line \(number), row"
        _ = try await card.pictureAtRest(of: label)
        let row = try #require(card.frame(label))
        let gutter = CGRect(
          x: row.minX + 2, y: row.minY + 1, width: text == .large ? 24 : 90,
          height: text == .large ? row.height - 2 : row.height * 0.4)
        #expect(try card.hasInk(in: gutter), "no number stands before line \(number)")
        parts[number] = try card.picture(of: gutter)
      }
      drawn.append(parts)
    }
    for number in [1, 4, 7] {
      let (first, second) = try (#require(drawn[0][number]), #require(drawn[1][number]))
      #expect(first.isAlike(second), "\(number) looks different in another row")
      for other in [1, 4, 7] where other != number {
        #expect(!first.isAlike(try #require(drawn[1][other])), "\(number) and \(other) look the same")
      }
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge],
    [CGFloat(320), 402])
  func theSentencesBetweenTheLinesAreDrawnWhole(_ text: UIContentSizeCategory, _ width: CGFloat) async throws {
    for change in [
      ChangeSamples.renumbered, ChangeSamples.oneStays(isRenumbered: true), ChangeSamples.realMarks,
      try ChangeSamples.shared("an indented block"),
    ] {
      let drawn = DrawnChange(change)
      #expect(drawn.parts.contains { if case .sentence = $0 { true } else { false } })
      let texts = try await ShownCard.shown(change, text).watched(width: width)
      ChatAllowCardTests.expectWhole(
        texts, drawing: drawn.path.rows + drawn.lines.flatMap(\.drawn.rows), width: width)
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func sendAgainOnAChangeSendsTheSameAnswerOnceMore() async throws {
    let card = try await ShownCard.shown(ChangeSamples.long)
    try await card.decide(.unknown)
    try #require(await card.reader.finds("Send Again") != nil, "\(card.reader.labels.suffix(8))")
    try await card.settleWhole()
    try await card.chat.tap("Send Again")
    #expect(await card.app.window.becomes(within: 5) { card.app.typing.answered.count == 2 }, "it didn't go out")
    let answers = card.app.typing.answered.map(\.answer)
    #expect(answers.allSatisfy { $0 == answers[0] && $0.decision == .allow })
  }

  @Test(.timeLimit(.minutes(1)))
  func theMarksLeaveInkWhereTheSpacesAre() async throws {
    var pictures: [ScreenPart] = []
    for line in ["x", "x      ", "\tx"] {
      let read = try #require(DrawnChange(ChangeSamples.created([line])).lines.first).read
      pictures.append(
        try await ShownCard.shown(ChangeSamples.created([line])).pictureAtRest(of: read))
    }
    #expect(!pictures[0].isAlike(pictures[1]) && !pictures[0].isAlike(pictures[2]))
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func aLongChangeComesUpAtItsTopAndIsAllowedOnlyBelowItsLastLine(_ text: UIContentSizeCategory) async throws {
    let card = try await ShownCard.shown(ChangeSamples.long, text)
    let labels = (1...150).map { "Comes, line \($0), step \($0)" }
    let (seen, title) = try (card.seen(), #require(card.frame("Claude asks to create this file on your Mac")))
    #expect(title.minY >= seen.minY && title.minY < seen.maxY, "the title \(title) isn't in \(seen)")
    let missing = labels.filter { card.reader.element($0) == nil }
    #expect(missing.isEmpty, "not drawn: \(missing)")
    let (last, allow) = try (#require(card.frame(labels[149])), #require(card.frame("Allow Once")))
    #expect(allow.minY >= last.maxY, "Allow Once is at \(allow), the last line at \(last)")
    #expect(try card.innerScrollViews().isEmpty, "a part of the card scrolls by itself")
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    for _ in 0..<3 {
      await card.settle()
      await card.passes()
    }
    #expect(card.allowing?.isSettled == true && card.allowing?.button == nil)
    #expect(await card.isEnabled("Allow Once") == false, "it can be allowed before its last line was in sight")
    #expect(await card.isEnabled("Don't Allow") == true)
    try await card.settleWhole()
    #expect(await card.app.window.becomes { card.isOn("Allow Once") }, "\(card.allowPlaces)")
    try card.scrollToTheTop()
    #expect(await card.app.window.becomes { !card.isOn("Allow Once") }, "it stays allowed out of sight")
  }

  nonisolated enum Longest: CaseIterable {
    case rows
    case oneLine
    case pairs
    case sentences

    @MainActor var change: ClaudeChange {
      switch self {
      case .rows: ChangeSamples.longest
      case .oneLine: ChangeSamples.oneLongLine
      case .pairs: ChangeSamples.allPairs
      case .sentences: ChangeSamples.brokenRuns
      }
    }
  }

  @Test(
    .timeLimit(.minutes(3)),
    arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge],
    Longest.allCases)
  func theLongestChangeIsDrawnToItsEnd(_ text: UIContentSizeCategory, _ longest: Longest) async throws {
    let card = try await ShownCard.shown(longest.change, text)
    try await card.windowSettles()
    let labels = DrawnChange(longest.change).parts.map {
      switch $0 {
      case .line(let line): line.read
      case .sentence(let words): words
      }
    }
    let (first, last) = try (#require(labels.first), #require(labels.last))
    let whole = { () throws -> CGRect in try #require(card.frame(first)).union(#require(card.frame(last))) }
    for part in [0.25, 0.5, 0.75, 1] {
      let (now, seen) = try (whole(), card.seen())
      try card.scroll(by: now.minY + now.height * part - (seen.minY + min(seen.height, 200)))
      await card.passes()
      let moved = try whole()
      let strip = CGRect(x: moved.minX, y: moved.minY + moved.height * part - 150, width: moved.width, height: 150)
      #expect(
        try card.hasInk(in: strip.intersection(card.seen())), "nothing is drawn at \(part) of \(moved.height) points")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func theNextChangeComesUpAtItsTop() async throws {
    let card = try await ShownCard.shown(ChangeSamples.long)
    try await card.settleWhole()
    let next = ChangeSamples.created((1...150).map { "other \($0)" })
    card.app.mac.list(ClaudeRequestList(requests: [ChangeSamples.request(2, next)]))
    try #require(await card.reader.finds("Done") != nil)
    try await card.chat.tap("Done")
    try #require(await card.reader.finds("Comes, line 1, other 1") != nil, "\(card.reader.labels.prefix(10))")
    await card.passes()
    let (seen, title) = try (card.seen(), #require(card.frame("Claude asks to create this file on your Mac")))
    #expect(title.minY >= seen.minY && title.maxY <= seen.maxY, "the title \(title) isn't in \(seen)")
    await card.settle()
    await card.passes()
    #expect(!card.isOn("Allow Once"), "the next change can be allowed unseen")
  }

  @Test(.timeLimit(.minutes(1)))
  func aShortChangeUnderAMenuCannotBeAllowed() async throws {
    let card = try await ShownCard.shown(ChangeSamples.short)
    try await card.settleWhole()
    #expect(await card.app.window.becomes { card.isOn("Allow Once") })
    try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
    #expect(await card.app.window.becomes { card.allowing?.isSettled == false && card.allowing?.button == nil })
    card.closesTheTabsMenu()
    try #require(await card.app.window.becomes { card.allowing?.button != nil })
    #expect(!card.isOn("Allow Once"), "it takes a tap as soon as the menu is closed")
  }

  @Test(.timeLimit(.minutes(1)))
  func aChangeWithoutRoomIsNotSeen() async throws {
    let card = try await ShownCard.shown(ChangeSamples.short)
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    let window = card.app.window.window
    let whole = window.frame
    window.frame.size.height = try whole.height - (card.boxTop() - card.barBottom())
    #expect(await card.app.window.becomes { card.allowing?.view == nil }, "it counts as seen: \(card.places)")
    window.frame = whole
    #expect(await card.app.window.becomes { card.allowing?.view != nil })
  }

  @Test(.timeLimit(.minutes(1)))
  func theWordsForARefusalNameTheChangeAndGoWithIt() async throws {
    let card = try await ShownCard.shown(ChangeSamples.short)
    try await card.settleWhole()
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    field.insertText("Keep the old name.")
    let stand = "Your words go with Don't Allow. Clear them to allow the change."
    #expect(await card.shows(stand), "\(card.reader.labels)")
    #expect(!card.isOn("Allow Once"))
    field.resignFirstResponder()
    try #require(await card.app.window.becomes { !keyboard.isUp }, "the keyboard stays")
    await card.passes()
    await card.settle()
    try await card.chat.tap("Don't Allow")
    #expect(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.deny(words: "Keep the old name.")])
    #expect(await card.shows("Don't allow this file change: Keep the old name."), "\(card.reader.labels)")
  }

  @Test(
    .timeLimit(.minutes(1)), arguments: ChangeEnding.allCases,
    [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theFootOfAClosedChangeSaysWhatBecameOfTheTap(
    _ ending: ChangeEnding, _ text: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.shown(ChangeSamples.short, text)
    try await card.decide(ending)
    if ending == .dropped {
      #expect(await card.shows(DropWords.dropped), "\(card.reader.labels)")
      #expect(card.reader.element("Allow Once") == nil && card.reader.element("Send Again") == nil)
      let answer = try await card.pictureAtRest(of: "Allow this file change once").darkest
      #expect(abs(try await card.pictureAtRest(of: DropWords.dropped).darkest - answer) < 20, "the outcome is paler")
    }
    if ending == .unknown {
      #expect(await card.shows(DropWords.unknown), "\(card.reader.labels)")
      #expect(card.reader.element("Send Again") != nil)
    }
    try await card.close()
    #expect(try card.isBetweenTheBars(ending.foot), "\(card.places)")
    #expect(try card.isBetweenTheBars("Done"), "\(card.places)")
    #expect(card.scrollsInTheFoot == 0, "the words of the foot scroll")
    #expect(card.reader.all(ending.foot).count == 1, "the outcome is said twice")
    let gone = card.reader.labels.contains { $0.contains("Claude no longer asks this.") }
    #expect(gone == [.notSent, .otherFirst, .untouched].contains(ending), "\(card.reader.labels.suffix(6))")
    let answer = ending == .refused ? "Don't allow this file change" : "Allow this file change once"
    #expect((card.reader.element(answer) != nil) == (ending != .untouched), "\(card.reader.labels.suffix(6))")
  }

  @Test(.timeLimit(.minutes(1)))
  func theDroppedWordsLeaveDoneInSightOverAKeyboardAtTheLargestText() async throws {
    let card = try await ShownCard.shown(ChangeSamples.short, .accessibilityExtraExtraExtraLarge)
    try await card.decide(.dropped)
    try await card.close()
    try card.isOverAKeyboard()
    #expect(await card.app.window.becomes(within: 3) { (try? card.isBetweenTheBars("Done")) == true }, "\(card.places)")
    let words = try #require(card.frame(DropWords.dropped))
    #expect(try words.minY >= card.barBottom() - 1, "the words begin at \(words): \(card.places)")
  }
}

extension ChatChangeCardTests {
  @Test(
    .timeLimit(.minutes(5)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge],
    [CGFloat(320), 402, 700])
  func everyLineOfAChangeIsDrawnToItsLastRow(_ text: UIContentSizeCategory, _ width: CGFloat) async throws {
    var made = MadeWords(state: 7)
    for _ in 0..<4 {
      let (goes, comes) = ((1...3).map { ($0, made.line()) }, (1...3).map { ($0, made.line()) })
      let change = ChangeSamples.edited(
        [
          goes.map { .goes($0.0, $0.1) } + comes.map { .comes($0.0, $0.1) }
            + [.stays(before: 4, after: 4, made.line())]
        ], (4, 4), [ChangeSamples.stay(4...4, 4...4)], at: "/" + made.line())
      let card = try await ShownCard.shown(change, text)
      let drawn = DrawnChange(change)
      let rows = drawn.path.rows + drawn.lines.flatMap(\.drawn.rows)
      ChatAllowCardTests.expectWhole(try await card.watched(width: width), drawing: rows, width: width)
    }
  }
}

extension ChatAllowCardTests {
  @Test(
    .timeLimit(.minutes(1)), arguments: [AllowSamples.request(1), ChangeSamples.request(1)],
    [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func allowOnceComesBackOnlyAfterTheSettlingTimeWhenTheWordsAreCleared(
    _ request: ClaudeRequest, _ text: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.list([request])
    try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels)")
    try await card.windowSettles()
    try await card.settleWhole()
    let words = { (words: String) in card.app.send(.projects(.chatAnswer(.refusalWordsChanged(words)))) }
    words("x")
    try #require(await card.app.window.becomes { !card.isOn("Allow Once") })
    try await card.settleWhole()
    let button = try #require(card.allowing?.button)
    words("")
    #expect(await card.shows("Allow Once"))
    #expect(card.allowing?.button == button, "the button left the screen, so the test proves nothing")
    #expect(!card.isOn("Allow Once"), "a finger on its way allows it when the words are cleared")
    await card.app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await card.passes()
    #expect(card.allowing?.button == button && !card.isOn("Allow Once"))
    await card.app.clock.advance(by: .milliseconds(1))
    #expect(await card.app.window.becomes { card.isOn("Allow Once") }, "\(card.allowPlaces)")
  }
}
