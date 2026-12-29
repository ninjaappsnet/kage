import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension ShownCard {
  var allowing: ChatAnswerState.Card? { app.state.projects.chatAnswer.card }

  /// Every line of the card was on the screen, and its last button long enough.
  func settleWhole() async throws {
    try await readsDown()
    try #require(await app.window.becomes { allowing?.view != nil && allowing?.button != nil }, "\(allowPlaces)")
    for _ in 0..<5 {
      await settle()
      if await app.window.becomes(within: 2, { allowing?.isSettled == true && allowing?.isButtonSettled == true }) {
        return
      }
    }
    try #require(allowing?.isSettled == true && allowing?.isButtonSettled == true, "\(allowPlaces)")
  }

  var allowPlaces: String {
    let places = ["Don't Allow", "Allow Once"].map {
      "\($0) \(frame($0).map { "\($0.minY) to \($0.maxY)" } ?? "nowhere")"
    }
    return places.joined(separator: ", ") + "; " + self.places
  }

  func passes() async { _ = await app.window.becomes(within: 0.3) { false } }

  func lineLabels(of command: ClaudeCommand) -> [String] {
    let lines = command.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard lines.count > 1 else { return lines.map(ChatAnswerWords.plain) }
    return lines.enumerated().map { "\($0.offset + 1), " + ChatAnswerWords.plain($0.element) }
  }
}

@MainActor
@Suite(.serialized)
struct ChatAllowCardTests {
  private typealias Samples = AllowSamples

  private func shown(
    _ command: ClaudeCommand, _ text: UIContentSizeCategory = .large
  ) async throws -> ShownCard {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.list([Samples.request(1, command)])
    try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels)")
    return card
  }

  @Test(.timeLimit(.minutes(1)))
  func everythingKagesHookWasHandedIsDrawn() async throws {
    let card = try await shown(Samples.whole)
    for text in [
      "Claude asks to run this command on your Mac", "1, rm -rf build", "2,   && make ⟨U+202E⟩tset",
      "Folder, as Claude Code names it, /Users/someone/project", "In the background, Yes, Claude goes on while it runs",
      "Time limit, 2 minutes", "Claude Code's sandbox, Asks to run outside it",
      "Claude's own words about it, which may be wrong, List⟨U+200B⟩ files",
    ] {
      #expect(await card.reader.finds(text) != nil, "\(text) isn't drawn: \(card.reader.labels)")
    }
    let raw = card.reader.labels.filter { $0.unicodeScalars.contains(where: DrawnNothing.names) }
    #expect(raw.isEmpty, "drawn raw: \(raw.map(DrawnNothing.codes))")
  }

  @Test(.timeLimit(.minutes(1)), arguments: LineEnds.codes.indices)
  func aLineEndInTheFolderIsItsCodeAndTheOtherWordsKeepTheirs(_ index: Int) async throws {
    let (end, code) = LineEnds.codes[index]
    let folder = { (end: String) in end + "/p/" + end + end + "folder" + end }
    let card = try await shown(ClaudeCommand(text: "ls\nmake", folder: folder(end), description: "one\ntwo"))
    for label in [
      "Folder, as Claude Code names it, " + folder(code), "1, ls", "2, make",
      "Claude's own words about it, which may be wrong, one\ntwo",
    ] {
      #expect(card.reader.element(label) != nil, "\(label) isn't drawn: \(card.reader.labels)")
    }
  }

  @Test func onlyWhatWasHandedIsSaidAndEveryFieldHasWords() {
    let folder = ChatAllowWords.Fact(name: ChatAllowWords.folder, value: "/p", isPath: true)
    #expect(ChatAllowWords.facts(of: ClaudeCommand(text: "ls", folder: "/p")) == [folder])
    let command = ClaudeCommand(
      text: "ls", folder: "/p", description: "", timeLimit: 1500, runsInBackground: false, leavesTheSandbox: false)
    #expect(
      ChatAllowWords.facts(of: command) == [
        folder, .init(name: ChatAllowWords.background, value: "No, Claude waits for it"),
        .init(name: ChatAllowWords.timeLimit, value: "1 second, 500 milliseconds"),
        .init(name: ChatAllowWords.sandbox, value: "Doesn't ask to leave it"),
        .init(name: ChatAllowWords.description, value: ""),
      ])
    for (time, words) in [(0, "0.0 milliseconds"), (0.5, "0.5 milliseconds"), (-1, "-1.0 milliseconds")] {
      let odd = ClaudeCommand(text: "ls", folder: "/p", timeLimit: time)
      #expect(ChatAllowWords.facts(of: odd).last?.value == words)
    }
  }

  @Test func theDrawnPiecesAreTheWholeTextAndEachIsShort() {
    let texts = [
      "", "ls -l", "a\n\nb\r\nc", String(repeating: "word ", count: 500), String(repeating: "W", count: 1201),
      String(repeating: "\u{200B}", count: 900), "a " + String(repeating: "b", count: 900) + " \n",
    ]
    for text in texts {
      let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
      #expect(ChatAllowWords.pieces(of: text).joined() == lines.joined())
      for line in lines { #expect(ChatAllowWords.pieces(of: line).joined() == line) }
      let drawn = ChatAllowWords.pieces(of: text).map { ChatAnswerWords.plain($0).unicodeScalars.count }
      #expect(drawn.allSatisfy { $0 <= ChatAllowWords.longestPiece }, "\(drawn)")
    }
    let words = ChatAllowWords.pieces(of: String(repeating: "word ", count: 500))
    #expect(words.count == 7 && words.allSatisfy { $0.hasSuffix("word ") }, "a word is drawn in two parts")
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func aLongCommandComesUpAtItsFirstLineAndIsAllowedOnlyBelowItsLast(_ text: UIContentSizeCategory) async throws {
    let card = try await shown(Samples.long, text)
    let labels = card.lineLabels(of: Samples.long)
    let seen = try card.seen()
    let first = try #require(card.frame(labels[0]))
    #expect(first.minY >= seen.minY && first.maxY <= seen.maxY, "the first line \(first) isn't in \(seen)")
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

  @Test(.timeLimit(.minutes(1)))
  func allowOnceWaitsForItselfAfterTheCardHasSettled() async throws {
    let card = try await shown(Samples.long)
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    await card.settle()
    try #require(await card.app.window.becomes { card.allowing?.isSettled == true })
    try await card.readsDown()
    try #require(await card.app.window.becomes { card.allowing?.button != nil }, "\(card.allowPlaces)")
    await card.app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await card.passes()
    #expect(!card.isOn("Allow Once"), "it takes a tap as soon as it comes in sight")
    await card.app.clock.advance(by: .milliseconds(1))
    #expect(await card.app.window.becomes { card.isOn("Allow Once") })
  }

  @Test(.timeLimit(.minutes(1)))
  func theNextCommandComesUpAtItsFirstLine() async throws {
    let card = try await shown(Samples.long)
    try await card.settleWhole()
    let next = ClaudeCommand(
      text: (1...150).map { "echo other \($0)" }.joined(separator: "\n"), folder: "/Users/someone/project")
    card.app.mac.list(ClaudeRequestList(requests: [Samples.request(2, next)]))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(10))")
    try await card.chat.tap("Done")
    try #require(await card.reader.finds("1, echo other 1") != nil)
    await card.passes()
    let (seen, first) = try (card.seen(), #require(card.frame("1, echo other 1")))
    #expect(first.minY >= seen.minY && first.maxY <= seen.maxY, "the first line \(first) isn't in \(seen)")
    await card.settle()
    await card.passes()
    #expect(!card.isOn("Allow Once"), "the next command can be allowed unseen")
  }

  @Test(.timeLimit(.minutes(1)))
  func aShortCommandUnderAMenuCannotBeAllowed() async throws {
    let card = try await shown(Samples.short)
    try await card.settleWhole()
    #expect(await card.app.window.becomes { card.isOn("Allow Once") })
    try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
    #expect(await card.app.window.becomes { card.allowing?.isSettled == false && card.allowing?.button == nil })
    card.closesTheTabsMenu()
    try #require(await card.app.window.becomes { card.allowing?.button != nil })
    #expect(!card.isOn("Allow Once"), "it takes a tap as soon as the menu is closed")
  }

  @Test(.timeLimit(.minutes(1)))
  func allowOnceIsSentAndSaidUntilTheMacConfirmsIt() async throws {
    let card = try await shown(Samples.short)
    try await card.settleWhole()
    try await card.chat.tap("Allow Once")
    #expect(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.allow])
    #expect(await card.shows("Allow this command once"), "\(card.reader.labels)")
    #expect(card.reader.element("Allow Once") == nil && card.reader.element("Don't Allow") == nil)
    card.app.typing.answerRun(.success(AnswerSamples.reply(.sent)))
    #expect(await card.shows("Sent to Claude"), "\(card.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func wordsInTheFieldTurnAllowOnceOffAndGoWithTheRefusal() async throws {
    let card = try await shown(Samples.short)
    try await card.settleWhole()
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    field.insertText("Use make instead.")
    #expect(await card.shows("Your words go with Don't Allow."), "\(card.reader.labels)")
    #expect(!card.isOn("Allow Once"))
    field.resignFirstResponder()
    try #require(await card.app.window.becomes { !keyboard.isUp }, "the keyboard stays")
    await card.passes()
    await card.settle()
    try await card.chat.tap("Don't Allow")
    #expect(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.deny(words: "Use make instead.")])
    #expect(await card.shows("Don't allow this command: Use make instead."), "\(card.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theFieldForARefusalHasItsWholeNameAboveIt(_ text: UIContentSizeCategory) async throws {
    let card = try await shown(Samples.short, text)
    try card.scrollToTheEnd()
    await card.passes()
    let field = try await card.ownWords().frameInWindow
    let name = try #require(
      card.reader.all(ChatAllowWords.wordsForClaude).map(\.accessibilityFrame).first { $0.maxY <= field.minY + 1 },
      "nothing names the field at \(field)")
    let line = UIFont.preferredFont(
      forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: text))
    let whole = (ChatAllowWords.wordsForClaude as NSString).boundingRect(
      with: CGSize(width: field.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
      attributes: [.font: line], context: nil)
    #expect(name.height >= whole.height - 2, "the name is \(name.height) high and needs \(whole.height)")
  }

  /// The limits of ``ClaudeCommand`` are what a card draws to its last line, not a guess.
  @Test(
    .timeLimit(.minutes(3)),
    arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge],
    Longest.allCases)
  func theLongestCommandIsDrawnToItsEnd(_ text: UIContentSizeCategory, _ longest: Longest) async throws {
    let command = longest.command
    let card = try await shown(command, text)
    try await card.windowSettles()
    let label =
      try command.description.map { ChatAllowWords.description + ", " + $0 }
      ?? #require(card.lineLabels(of: command).last)
    for part in [0.25, 0.5, 0.75, 1] {
      let whole = try Self.lines(from: card.lineLabels(of: command)[0], to: label, in: card)
      let seen = try card.seen()
      try card.scroll(by: whole.minY + whole.height * part - (seen.minY + min(seen.height, 200)))
      await card.passes()
      let now = try Self.lines(from: card.lineLabels(of: command)[0], to: label, in: card)
      let strip = CGRect(x: now.minX, y: now.minY + now.height * part - 150, width: now.width, height: 150)
      #expect(
        try card.hasInk(in: strip.intersection(card.seen())), "nothing is drawn at \(part) of \(now.height) points")
    }
  }

  nonisolated enum Longest: CaseIterable {
    case lines
    case words
    case oneWord
    case description
    case linesOfTheDescription
    case oneCharacter

    var command: ClaudeCommand {
      let longest = ClaudeCommand.longestInput
      return switch self {
      case .lines:
        ClaudeCommand(text: Array(repeating: "x", count: ClaudeCommand.mostLines).joined(separator: "\n"), folder: "/")
      case .words: ClaudeCommand(text: String(repeating: "word ", count: longest / 5 - 8), folder: "/")
      case .oneWord: ClaudeCommand(text: String(repeating: "W", count: longest - 40), folder: "/")
      case .oneCharacter:
        ClaudeCommand(text: "a" + String(repeating: "\u{200D}", count: 3_000) + "END", folder: "/")
      case .description:
        ClaudeCommand(text: "ls", folder: "/", description: String(repeating: "word ", count: longest / 5 - 16))
      case .linesOfTheDescription:
        ClaudeCommand(
          text: "ls", folder: "/",
          description: Array(repeating: "x", count: ClaudeCommand.mostLines).joined(separator: "\n"))
      }
    }
  }

  private static func lines(from first: String, to last: String, in card: ShownCard) throws -> CGRect {
    let (first, last) = (try #require(card.frame(first)), try #require(card.frame(last)))
    return first.union(last)
  }
}
