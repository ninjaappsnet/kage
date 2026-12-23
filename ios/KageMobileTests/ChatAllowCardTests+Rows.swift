import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// Every row of every text the card draws from Claude's words is on the screen.
extension ChatAllowCardTests {
  private nonisolated static let sizes = [
    UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge,
  ]
  private static let below = "\u{333}\u{323}\u{347}\u{353}"
  private static let joiner = "\u{200D}"
  static let longWords = [
    "echo " + String(repeating: "a" + String(repeating: below, count: 3), count: 30),
    "echo a" + String(repeating: joiner, count: 3_000) + "END",
  ]

  @Test(.timeLimit(.minutes(2)), arguments: sizes)
  func theLastRowOfEveryPieceOfALongWordIsDrawn(_ text: UIContentSizeCategory) async throws {
    for word in Self.longWords {
      let card = try await ShownCard()
      try card.fillsTheScreen()
      card.use(text)
      try await card.list([AllowSamples.request(1, ClaudeCommand(text: word + "\nls", folder: "/p"))])
      try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels.map { $0.prefix(40) })")
      let texts = try await card.watched()
      Self.expectWhole(texts, of: [word, "ls", "/p"], width: card.app.window.window.bounds.width)
      let tallest = try #require(texts.all.indices.max { texts.all[$0].rows.count < texts.all[$1].rows.count })
      for index in [texts.all.indices.first { texts.all[$0].rows.count > 2 }, tallest].compactMap(\.self) {
        let first = try #require(texts.all[index].rows.last)
        try card.scroll(by: first.minY - (card.seen().minY + 40))
        await card.passes()
        let last = try #require(texts.all[index].rows.last)
        #expect(try card.seen().contains(last), "\(last) isn't on the screen")
        #expect(try card.hasInk(in: last), "nothing is drawn in the last row of piece \(index), at \(last)")
      }
    }
  }

  @Test(.timeLimit(.minutes(5)), arguments: sizes, [CGFloat(320), 375, 402, 700])
  func everyTextOfClaudesIsDrawnToItsLastRow(_ text: UIContentSizeCategory, _ width: CGFloat) async throws {
    var made = MadeWords(state: 5)
    for number in 0..<4 {
      let command = ClaudeCommand(
        text: (0..<4).map { _ in made.line() }.joined(separator: "\n"), folder: "/" + made.line(),
        description: made.line() + "\n" + made.line())
      let question = ClaudeQuestion(
        text: made.line(), header: made.line(),
        options: (0..<3).map { .init(label: "\($0)" + made.line(), description: made.line()) }, allowsSeveral: false)
      let words = [command.text, command.folder, command.description].compactMap(\.self)
      let asked =
        [question.text, question.header, question.text + " " + question.options[0].label]
        + question.options.flatMap { [$0.label, $0.description] }
      let hint = made.line()
      for asks in [
        Asks(requests: [AllowSamples.request(number, command)], words: words),
        Asks(requests: [AnswerSamples.request(number, question)], chosen: question.options[0].label, words: asked),
        Asks(waiting: ClaudeWaiting(kind: .permission, words: hint), words: [hint]),
      ] {
        let card = try await ShownCard()
        card.use(text)
        try await card.list(asks.requests, waiting: asks.waiting)
        try #require(await card.app.window.becomes { card.app.state.projects.chatAnswer.listed != nil })
        if let chosen = asks.chosen {
          try #require(await card.app.window.becomes { card.app.state.projects.chatAnswer.card != nil })
          card.app.send(.projects(.chatAnswer(.optionTapped(question: 0, label: chosen))))
        }
        Self.expectWhole(try await card.watched(width: width), of: asks.words, width: width)
      }
    }
  }

  @Test(.timeLimit(.minutes(5)), arguments: DynamicTypeSize.allCases)
  func ordinaryLongTextIsDrawnToItsLastRow(_ size: DynamicTypeSize) async throws {
    var made = MadeWords(state: 21)
    let twelve = (0..<12).map {
      "Echo 'line \($0) of a file that is written here \($0 % 3 == 0 ? "ÉÅ ✅" : "and more")"
        + " and goes on to the next row' >> notes.txt"
    }
    .joined(separator: "\n")
    for number in 0..<5 {
      let command = ClaudeCommand(
        text: twelve + "\n" + made.ordinaryLines(12, upTo: 160), folder: "/" + made.ordinaryLines(1, upTo: 100),
        description: made.ordinaryLines(12, upTo: 40))
      let descriptions =
        [twelve] + (0..<11).map { _ in made.ordinaryLines(Int.random(in: 2...12, using: &made), upTo: 40) }
      let question = ClaudeQuestion(
        text: made.ordinaryLines(6, upTo: 40), header: "Header",
        options: descriptions.enumerated().map { .init(label: "Option \($0.offset)", description: $0.element) },
        allowsSeveral: false)
      let words = [command.text, command.folder, command.description].compactMap(\.self)
      for asks in [
        Asks(requests: [AllowSamples.request(number, command)], words: words),
        Asks(
          requests: [AnswerSamples.request(number, question)], words: [question.text, question.header] + descriptions),
      ] {
        let card = try await ShownCard()
        card.use(UIContentSizeCategory(size))
        try await card.list(asks.requests)
        try #require(await card.app.window.becomes { card.app.state.projects.chatAnswer.card != nil })
        Self.expectWhole(try await card.watched(width: 402), of: asks.words, width: 402)
      }
    }
  }

  private struct Asks {
    var requests: [ClaudeRequest] = []
    var waiting: ClaudeWaiting?
    var chosen: String?
    let words: [String]
  }

  private static func expectWhole(_ texts: DrawnTexts, of words: [String], width: CGFloat) {
    expectWhole(texts, drawing: words.flatMap { DrawnWords($0).rows }, width: width)
  }

  static func expectWhole(_ texts: DrawnTexts, drawing rows: [DrawnWords.Row], width: CGFloat) {
    let cut = texts.all.filter(\.isCut)
    #expect(cut.isEmpty, "\(cut.count) of \(texts.all.count) texts end in …: \(cut.map(\.rows.count)) rows")
    #expect(texts.all.count >= rows.count)
    var drawn = texts.all.map(\.characters)
    for row in rows where row.isCountable {
      let length = row.words.unicodeScalars.count
      guard let place = drawn.firstIndex(of: length) else {
        Issue.record("no text draws all \(length) characters of \(row.words.prefix(30))")
        continue
      }
      drawn.remove(at: place)
    }
    for text in texts.all {
      #expect(text.rows.allSatisfy { $0.minX >= 0 && $0.maxX <= width + 0.5 }, "a row leaves the card at its side")
      #expect(zip(text.rows, text.rows.dropFirst()).allSatisfy { $0.maxY <= $1.minY + 0.5 }, "rows overlap")
    }
  }
}

extension DrawnWords.Row {
  /// SwiftUI counts neither the spaces a row ends with nor the letters of a cluster.
  fileprivate var isCountable: Bool {
    !pieces.isEmpty && pieces.allSatisfy { $0.isHidden || $0.text.utf8.allSatisfy { $0 > 0x20 && $0 < 0x80 } }
  }
}

/// Lines of made-up words, with and without what is drawn as codes, alike in every run.
struct MadeWords: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return state ^ (state >> 29)
  }

  /// Lines a person would write, a few of them with letters that stand higher than the others.
  mutating func ordinaryLines(_ count: Int, upTo most: Int) -> String {
    let words = [
      "git", "commit", "the", "login", "page", "Keep", "notes.txt", "configuration", "install", "files,", "a",
    ]
    return (0..<count).map { _ in
      var line = (0..<Int.random(in: 6...most, using: &self)).map { _ in words.randomElement(using: &self) ?? "" }
      if let high = ["", "✅", "ÉÅ", "日本語"].randomElement(using: &self), !high.isEmpty {
        line.insert(high, at: Int.random(in: 0...line.count, using: &self))
      }
      return line.joined(separator: " ")
    }
    .joined(separator: "\n")
  }

  mutating func line() -> String {
    (0..<Int.random(in: 1...6, using: &self)).map { _ in
      switch Int.random(in: 0...5, using: &self) {
      case 0: "a" + String(repeating: "\u{200D}", count: Int.random(in: 1...130, using: &self))
      case 1: String(repeating: "g\u{333}\u{323}\u{347}\u{353}", count: Int.random(in: 1...40, using: &self))
      case 2: String(repeating: "word ", count: Int.random(in: 1...60, using: &self))
      case 3: String(repeating: "É日ष्ट्रीय", count: Int.random(in: 1...20, using: &self))
      case 4: "--flag=\u{202E}" + String(repeating: "x", count: Int.random(in: 1...90, using: &self))
      default: "echo "
      }
    }.joined()
  }
}
