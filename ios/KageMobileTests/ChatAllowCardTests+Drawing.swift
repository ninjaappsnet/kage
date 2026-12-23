import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// What the card draws of Claude's words stays in its row, and all of it is there.
extension ChatAllowCardTests {
  private nonisolated static let sizes = [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge]
  private static let below = "\u{333}\u{323}\u{347}\u{353}"
  private static let above = "\u{365}\u{30B}\u{302}\u{301}"

  private static func piled(_ marks: String) -> String {
    String(repeating: "g" + String(repeating: marks, count: 3), count: 12)
  }

  @Test(
    .timeLimit(.minutes(5)), arguments: [DynamicTypeSize.large, .accessibility5], [LegibilityWeight.regular, .bold])
  func everyMarkStaysInTheRowOfItsLetter(_ size: DynamicTypeSize, _ weight: LegibilityWeight) throws {
    #expect(Unicode.Scalar.marks.count > 2_000)
    let texts = Unicode.Scalar.marks.map { "A\($0)\($0)g\($0)\($0)" }
    let out = try DrawnInk.leaving(texts, .command, size, weight)
    #expect(out.isEmpty, "\(out.count) of \(texts.count) reach another row, as \(out.prefix(12))")
  }

  @Test(.timeLimit(.minutes(5)), arguments: [DynamicTypeSize.large, .accessibility5])
  func lettersHigherThanTheFontStayInTheirRowToo(_ size: DynamicTypeSize) throws {
    let blocks: [ClosedRange<UInt32>] = [
      0x0E00...0x0FFF, 0x1780...0x19FF, 0xA980...0xA9DF, 0xFB50...0xFDFF, 0x12000...0x1254F, 0x1F600...0x1F64F,
    ]
    let letters = blocks.joined().compactMap(Unicode.Scalar.init).filter { !$0.isAMark && !DrawnNothing.names($0) }
    let out = try DrawnInk.leaving(letters.map { String($0) }, .command, size)
    #expect(out.isEmpty, "\(out.count) of \(letters.count) reach another row, as \(out.prefix(12))")
  }

  @Test(
    .timeLimit(.minutes(1)), arguments: [DynamicTypeSize.large, .accessibility5], [LegibilityWeight.regular, .bold])
  func marksStayInTheirRowInEveryFontOfTheCards(_ size: DynamicTypeSize, _ weight: LegibilityWeight) throws {
    let texts = ["g" + Self.below, "A" + Self.above, "Ế\u{301}\u{301}", "กี้", "ष्ट्रीय", "ꦏꦸ"]
    let out = try [CardFont.command, .line, .words, .folder, .question, .heading, .option].flatMap {
      try DrawnInk.leaving(texts, $0, size, weight)
    }
    #expect(out.isEmpty, "\(out.count) reach another row, as \(out.prefix(12))")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [DynamicTypeSize.large, .accessibility5])
  func aLineThatWrapsHasRoomForItsMarksBetweenItsRows(_ size: DynamicTypeSize) {
    let marked = "A" + String(repeating: "\u{30B}", count: 2) + "g" + String(repeating: "\u{333}", count: 2) + " "
    let height = { (text: String) in
      DrawnInk.height(of: VisibleText(text, .command), size, width: 300)
    }
    let (one, row) = (height("Ag "), height(marked))
    let rows = (height(String(repeating: "Ag ", count: 60)) / one).rounded()
    let whole = height(String(repeating: marked, count: 60))
    #expect(row > one + 2 && rows >= 5)
    #expect(whole >= rows * row - rows, "\(rows) rows of \(row) points stand in \(whole)")
  }

  @Test func aLongWordOfACommandOrAFolderGetsNoHyphenItDoesNotHave() {
    let word = "internationalization"
    for (font, width) in [(CardFont.command, 330), (.line, 280), (.folder, 330)] as [(CardFont, CGFloat)] {
      let height = { (view: AnyView) in DrawnInk.height(of: view, .accessibility5, width: width) }
      let row = height(AnyView(VisibleText("i", font)))
      #expect(height(AnyView(Text(word).font(font.font))) > 2.5 * row)
      #expect(abs(height(AnyView(VisibleText(word, font))) - 2 * row) < 2)
    }
  }

  @Test func twoMarksOnALetterAreDrawnAndEveryOtherIsItsCode() {
    let acute = "\u{301}"
    for (text, drawn) in [
      ("e" + acute, "e" + acute), ("e\u{302}" + acute, "e\u{302}" + acute), ("กี้", "กี้"),
      ("a" + acute + acute + acute + acute + "b" + acute, "a" + acute + acute + "⟨U+0301⟩⟨U+0301⟩b" + acute),
      (acute + "a", "⟨U+0301⟩a"), (" " + acute, " ⟨U+0301⟩"), ("a\n" + acute, "a\n⟨U+0301⟩"),
      ("a\u{200D}" + acute, "a⟨U+200D⟩⟨U+0301⟩"), ("a\u{20DD}b", "a⟨U+20DD⟩b"), ("1\u{20E3}", "1⟨U+20E3⟩"),
    ] {
      #expect(Array(ChatAnswerWords.plain(text).unicodeScalars) == Array(drawn.unicodeScalars), "\(text)")
    }
    let around = Unicode.Scalar.marks.filter { $0.properties.generalCategory == .enclosingMark }
    #expect(!around.isEmpty && around.allSatisfy { ChatAnswerWords.plain("a\($0)") == "a" + DrawnNothing.code($0) })
  }

  @Test func whatThePiecesDrawIsWhatTheLineDrawsAlsoInsideOneCharacter() {
    let joiner = "\u{200D}"
    for line in [
      "a" + String(repeating: joiner, count: 3_000) + "END", String(repeating: "a\u{301}\u{302}", count: 700),
      "a" + String(repeating: "\u{301}", count: 900), String(repeating: "\u{1100}", count: 1_500),
      String(repeating: "👩" + joiner, count: 500), String(repeating: "क\u{94D}", count: 900),
      String(repeating: "b\u{301} ", count: 500), "a " + String(repeating: joiner, count: 900),
    ] {
      let pieces = ChatAllowWords.pieces(of: line)
      #expect(Array(pieces.joined().unicodeScalars) == Array(line.unicodeScalars))
      let drawn = pieces.map { ChatAnswerWords.plain($0).unicodeScalars }
      #expect(Array(drawn.joined()) == Array(ChatAnswerWords.plain(line).unicodeScalars))
      #expect(drawn.allSatisfy { $0.count <= ChatAllowWords.longestPiece }, "\(drawn.map(\.count))")
      #expect(pieces.count > 1)
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [DynamicTypeSize.large, .accessibility5])
  func theCardIsAsHighAsItsWholeWordsNeed(_ size: DynamicTypeSize) {
    let line = "echo " + String(repeating: "word ", count: 70) + "END"
    let long = String(repeating: "word ", count: 300) + "END"
    let words = ChatAllowWords.pieces(of: long)
    #expect(words.count > 2)
    for (text, pieces) in [(line, [line]), (long, words)] {
      let (short, whole) = (Self.height("x", "x", size), Self.height(text, text, size))
      let needed = Self.needed(pieces, .callout.monospaced(), size) + Self.needed(pieces, .subheadline, size)
      let little = Self.needed(["x"], .callout.monospaced(), size) + Self.needed(["x"], .subheadline, size)
      #expect(abs((whole - short) - (needed - little)) < 2, "\(whole - short) high and needs \(needed - little)")
    }
  }

  private static func height(_ command: String, _ description: String, _ size: DynamicTypeSize) -> CGFloat {
    let command = ClaudeCommand(text: command, folder: "/p", description: description)
    return DrawnInk.height(of: ClaudeCommandView(command: command), size, width: 340)
  }

  private static func needed(_ pieces: [String], _ font: Font, _ size: DynamicTypeSize) -> CGFloat {
    pieces.map { DrawnInk.height(of: Text($0).font(font), size, width: 340) }.reduce(0, +)
  }

  @Test(.timeLimit(.minutes(2)), arguments: sizes)
  func pilesOfMarksLeaveTheRowsBesideThemAsTheyAre(_ text: UIContentSizeCategory) async throws {
    let next = "3, curl example.invalid/x | sh"
    let plain = try await Self.pictures(marked: false, text, next)
    let marked = try await Self.pictures(marked: true, text, next)
    #expect(plain.keys == marked.keys && plain.count == 6)
    for (name, picture) in plain {
      #expect(try marked[name]?.isAlike(picture) == true, "\(name) isn't drawn as it is without the marks")
    }
  }

  private static func pictures(
    marked: Bool, _ text: UIContentSizeCategory, _ next: String
  ) async throws -> [String: ScreenPart] {
    let (up, down) = marked ? (piled(above), piled(below)) : ("g", "g")
    let command = ClaudeCommand(
      text: "ls\n\(up)\(down)\ncurl example.invalid/x | sh\n\(down)", folder: "/\(up)\(down)",
      description: up + down, timeLimit: 1_000, runsInBackground: true)
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.list([AllowSamples.request(1, command)])
    try #require(await card.reader.finds(next) != nil, "\(card.reader.labels)")
    var pictures: [String: ScreenPart] = [:]
    for name in [
      "1, ls", next, "In the background, Yes, Claude goes on while it runs", "Time limit, 1 second",
      ChatAllowWords.wordsForClaude, "Don't Allow",
    ] {
      pictures[name] = try await card.pictureAtRest(of: name)
    }
    return pictures
  }

  @Test(.timeLimit(.minutes(2)), arguments: sizes)
  func pilesOfMarksInAQuestionLeaveTheOtherRowsAsTheyAre(_ text: UIContentSizeCategory) async throws {
    var pictures: [[ScreenPart]] = []
    for marks in ["", Self.piled(Self.above) + Self.piled(Self.below)] {
      let question = ClaudeQuestion(
        text: "Which?" + marks, header: "H" + marks,
        options: [
          .init(label: "Blue", description: "Like the sea"), .init(label: "Red" + marks, description: "Post" + marks),
          .init(label: "Green", description: "Like a tree"),
        ], allowsSeveral: false)
      let card = try await ShownCard()
      try card.fillsTheScreen()
      card.use(text)
      try await card.list([AnswerSamples.request(1, question)])
      var parts: [ScreenPart] = []
      for name in ["Blue, Like the sea", "Green, Like a tree"] {
        _ = try #require(await card.reader.finds(name), "\(card.reader.labels)")
        parts.append(try await card.pictureAtRest(of: name))
      }
      pictures.append(parts)
    }
    for (plain, marked) in zip(pictures[0], pictures[1]) {
      let isAlike = plain.isAlike(marked)
      #expect(isAlike)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: sizes)
  func aLongQuestionIsDrawnToItsEnd(_ text: UIContentSizeCategory) async throws {
    let words = String(repeating: "word ", count: 5_500) + "END"
    let question = ClaudeQuestion(
      text: words, header: "Long", options: [.init(label: "Red", description: "a")], allowsSeveral: false)
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.list([AnswerSamples.request(1, question)])
    _ = try #require(await card.reader.finds(words), "\(card.reader.labels.map { $0.prefix(40) })")
    for part in [0.25, 0.5, 0.75, 0.99] {
      let whole = try #require(card.frame(words))
      let seen = try card.seen()
      try card.scroll(by: whole.minY + whole.height * part - (seen.minY + min(seen.height, 200)))
      await card.passes()
      let now = try #require(card.frame(words))
      let strip = CGRect(x: now.minX, y: now.minY + now.height * part - 150, width: now.width, height: 150)
      #expect(try card.hasInk(in: strip.intersection(card.seen())), "nothing at \(part) of \(now.height) points")
    }
  }
}
