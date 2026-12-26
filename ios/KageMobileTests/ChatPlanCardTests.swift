import SwiftUI
import Synchronization
import Testing
import UIKit

@testable import KageMobileKit

extension DrawnWords {
  /// The text these rows draw, with every code read back as the character it stands for.
  fileprivate var readBack: String {
    var text = String.UnicodeScalarView()
    for piece in rows.flatMap(\.pieces) {
      guard piece.isHidden else {
        text.append(contentsOf: piece.text.unicodeScalars)
        continue
      }
      text.append(
        contentsOf: piece.text.split(separator: "⟨U+").compactMap { UInt32($0.dropLast(), radix: 16) }
          .compactMap(Unicode.Scalar.init))
    }
    return String(text)
  }
}

/// The addresses anything in the app loads meanwhile. Nothing leaves the simulator.
final class LoadsRecord: URLProtocol {
  static let loads = Mutex<[String]>([])

  override static func canInit(with request: URLRequest) -> Bool { true }

  override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    Self.loads.withLock { $0.append(request.url?.absoluteString ?? "?") }
    client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
  }

  override func stopLoading() {}
}

extension ShownCard {
  static func shown(plan text: String, _ size: UIContentSizeCategory = .large) async throws -> ShownCard {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([PlanSamples.request(1, text)])
    try #require(await card.reader.finds(PlanSamples.title) != nil, "\(card.reader.labels.prefix(30))")
    return card
  }
}

@MainActor
@Suite(.serialized)
struct ChatPlanCardTests {
  private static let samples = [
    PlanSamples.tidy, PlanSamples.marks, PlanSamples.hidden, PlanSamples.looksLikeACode, PlanSamples.long,
    PlanSamples.longest, PlanSamples.oneLine, "one line", "\n\n\nafter blanks\n\n\n",
  ]

  private static func lines(_ text: String) -> [String] {
    text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
  }

  @Test func theDrawnRowsReadBackAreThePlan() {
    var words = MadeWords(state: 7)
    let made = (0..<400).map { _ in PlanSamples.random(&words) }
    for text in Self.samples + made {
      let drawn = DrawnPlan(ClaudePlan(text: text))
      let back = drawn.lines.map(\.drawn.readBack).joined(separator: "\n")
      #expect(
        Array(back.unicodeScalars) == Array(text.unicodeScalars), "\(text.prefix(60).debugDescription) isn't drawn")
      let ends = drawn.lines.map { $0.drawn.rows.count(where: \.endsItsLine) }
      #expect(ends.allSatisfy { $0 == 1 }, "a line is drawn as several")
    }
  }

  @Test func headingsAreBoldAndCodeAndTablesInFixedWidth() {
    typealias Kind = DrawnPlan.Kind
    let cases: [(String, [Kind])] = [
      (
        "# a\n## b ##\n###### c\n####### d\n#e\n#\n   # f\n    # g\n\\# h",
        [
          .heading, .heading, .heading, .words, .words, .heading, .heading, .words, .words,
        ]
      ),
      ("a\n```swift\n# b\n\n```\nc", [.words, .fixedWidth, .fixedWidth, .fixedWidth, .fixedWidth, .words]),
      ("````\n```\n~~~~\n````\na", [.fixedWidth, .fixedWidth, .fixedWidth, .fixedWidth, .words]),
      ("  - ~~~\n~~~\n```\n~~~ x\n~~~\nb", [.words, .fixedWidth, .fixedWidth, .fixedWidth, .fixedWidth, .words]),
      ("```\nnever closed\n# a", [.fixedWidth, .fixedWidth, .fixedWidth]),
      ("```inline```\na", [.words, .words]),
      ("| a | b |\n|---|:-:|\n| 1 | 2 |\n\n| c | d |", [.fixedWidth, .fixedWidth, .fixedWidth, .words, .words]),
      ("a | b\n--|--\n1 | 2\n# c", [.fixedWidth, .fixedWidth, .fixedWidth, .heading]),
      ("a\n---\n|\n|", [.words, .words, .words, .words]),
      ("", [.words]), ("\n", [.words, .words]),
      ("| a |\r\n|---|\r\n\r\nb", [.fixedWidth, .fixedWidth, .words, .words]),
    ]
    for (text, kinds) in cases {
      #expect(DrawnPlan(ClaudePlan(text: text)).lines.map(\.kind) == kinds, "\(text.debugDescription)")
    }
  }

  /// Which of the card's texts are the plan's rows, one after the other.
  /// SwiftUI doesn't count the spaces a row on the screen ends with, and counts letters of a cluster as one.
  private static func rows(of plan: String, in texts: DrawnTexts) -> Range<Int>? {
    let rows = lines(plan).flatMap { DrawnWords($0).rows }
    let drawn = texts.all.map(\.characters)
    let isDrawn = { (row: DrawnWords.Row, count: Int) in
      let scalars = row.words.unicodeScalars
      guard row.pieces.allSatisfy({ $0.isHidden || $0.text.utf8.allSatisfy { $0 < 0x80 } }) else { return count > 0 }
      return (scalars.count { $0 != " " }...max(scalars.count, 1)).contains(count)
    }
    let start = drawn.indices.first { start in
      drawn.count - start >= rows.count && zip(rows, drawn[start...]).allSatisfy(isDrawn)
    }
    return start.map { $0..<$0 + rows.count }
  }

  private static func expectEveryRow(
    _ texts: DrawnTexts, of plan: String, width: CGFloat, _ place: SourceLocation = #_sourceLocation
  ) {
    let rows = Self.rows(of: plan, in: texts)
    #expect(
      rows != nil, "the plan's rows aren't drawn one after the other among \(texts.all.count) texts",
      sourceLocation: place)
    #expect(texts.all.count(where: \.isCut) == 0, "a text ends in …", sourceLocation: place)
    #expect(texts.all.allSatisfy { !$0.rows.isEmpty }, "a text draws no row", sourceLocation: place)
    let tops = (rows ?? 0..<0).compactMap { texts.all[$0].rows.first?.minY }
    #expect(zip(tops, tops.dropFirst()).allSatisfy { $0 < $1 }, "the lines are out of order", sourceLocation: place)
    for text in texts.all {
      let isWithin = text.rows.allSatisfy { $0.minX >= 0 && $0.maxX <= width + 0.5 }
      #expect(isWithin, "a row leaves the card at its side", sourceLocation: place)
      let height = (text.rows.last?.maxY ?? 0) - (text.rows.first?.minY ?? 0)
      #expect(height < 5_000, "iOS draws nothing of a text \(height) points high", sourceLocation: place)
    }
  }

  @Test(.timeLimit(.minutes(5)), arguments: DynamicTypeSize.allCases)
  func everyRowOfTheLongestPlansIsOnTheCardAtEveryTextSize(_ size: DynamicTypeSize) async throws {
    for plan in [PlanSamples.longest, PlanSamples.oneLine, PlanSamples.oneWord] {
      let texts = try await ShownCard.shown(plan: plan, UIContentSizeCategory(size)).watched(width: 402)
      Self.expectEveryRow(texts, of: plan, width: 402)
    }
  }

  @Test(
    .timeLimit(.minutes(5)), arguments: [DynamicTypeSize.xSmall, .large, .accessibility5], [CGFloat(320), 375, 700])
  func everyRowIsOnTheCardAtEveryWidth(_ size: DynamicTypeSize, _ width: CGFloat) async throws {
    var words = MadeWords(state: 11)
    let made = (0..<4).map { _ in PlanSamples.random(&words) }
    for plan in [PlanSamples.marks, PlanSamples.hidden, PlanSamples.oneHeading, PlanSamples.oneCodeLine] + made {
      let texts = try await ShownCard.shown(plan: plan, UIContentSizeCategory(size)).watched(width: width)
      Self.expectEveryRow(texts, of: plan, width: width)
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theFirstTheTallestAndTheLastRowLeaveInkOnTheScreen(_ size: UIContentSizeCategory) async throws {
    for plan in [PlanSamples.long, PlanSamples.oneWord, PlanSamples.oneHeading, PlanSamples.oneCodeLine] {
      let card = try await ShownCard.shown(plan: plan, size)
      let texts = try await card.watched()
      let inked = try #require(Self.rows(of: plan, in: texts)).filter { texts.all[$0].characters > 1 }
      let tallest = try #require(inked.max { texts.all[$0].rows.count < texts.all[$1].rows.count })
      let last = try #require(
        inked.last { texts.all[$0].rows.last.map { $0.minY > texts.all[tallest].rows[0].minY } == true })
      for index in [try #require(inked.first), tallest, last] {
        let row = try #require(texts.lastRowInWindow(of: index))
        try card.scroll(by: row.minY - (card.seen().minY + 40))
        await card.passes()
        let drawn = try #require(texts.lastRowInWindow(of: index))
        #expect(try card.seen().insetBy(dx: 0, dy: -1).contains(drawn), "\(drawn) isn't in sight, \(card.places)")
        #expect(try card.hasInk(in: drawn), "nothing is drawn in the last row of text \(index) at \(drawn)")
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func voiceOverReadsEveryLineAsItIsDrawnAndNothingElseOfThePlan(_ size: UIContentSizeCategory) async throws {
    for plan in Self.samples {
      let card = try await ShownCard.shown(plan: plan, size)
      let sentence = size.isAccessibilityCategory ? [PlanCardWords.approving, "Open Terminal"] : []
      let expected = sentence + Self.lines(plan).map(ChatAnswerWords.plain).filter { !$0.allSatisfy { $0 == " " } }
      let labels = card.reader.labels
      let start = try #require(labels.firstIndex(of: PlanSamples.title)) + 1
      let read = Array(labels.dropFirst(start).prefix(expected.count))
      let trimmed = { (line: String) in String(line.reversed().drop { $0 == " " }.reversed()) }
      #expect(read.map(trimmed) == expected.map(trimmed), "\(plan.prefix(40).debugDescription)")
      let raw = labels.filter { $0.unicodeScalars.contains(where: DrawnNothing.names) }
      #expect(raw.isEmpty, "drawn raw: \(raw.map(DrawnNothing.codes))")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func noLinkOpensNoPictureIsLoadedAndNothingScrollsByItself() async throws {
    URLProtocol.registerClass(LoadsRecord.self)
    defer { URLProtocol.unregisterClass(LoadsRecord.self) }
    LoadsRecord.loads.withLock { $0 = [] }
    let planted = try #require(URL(string: "https://example.com/planted"))
    _ = try? await URLSession.shared.data(from: planted)
    let card = try await ShownCard.shown(plan: PlanSamples.marks)
    #expect(await card.shows("[Kage's site](https://example.com/another-place)"), "\(card.reader.labels)")
    #expect(await card.shows("![a picture](https://example.com/picture.png)"), "\(card.reader.labels)")
    await card.passes()
    #expect(card.reader.links.isEmpty, "a link can be opened: \(card.reader.links)")
    #expect(LoadsRecord.loads.withLock { $0 } == [planted.absoluteString])
    #expect(try card.innerScrollViews().isEmpty, "a part of the card scrolls by itself")
  }

  @Test(.timeLimit(.minutes(1)))
  func aHeadingIsDrawnBolderAndCodeWithLettersOfOneWidth() async throws {
    let width = { (texts: DrawnTexts, index: Int) in texts.all[index].rows.first?.width ?? 0 }
    let words = try await ShownCard.shown(plan: "#MMMM\niiii\nMMMM").watched()
    let marked = try await ShownCard.shown(plan: "# MMMM\n```\niiii\nMMMM").watched()
    #expect(width(marked, 1) > width(words, 1) * 1.05, "the heading isn't bolder")
    #expect(abs(width(marked, 3) - width(marked, 4)) < 0.5, "code isn't in fixed width")
    #expect(width(words, 2) < width(words, 3) * 0.7)
  }

  @Test func aLongWordOfAPlanGetsNoHyphenItDoesNotHave() {
    let word = "internationalization"
    for (font, width) in [(CardFont.plan, 330), (.planHeading, 330), (.line, 280)] as [(CardFont, CGFloat)] {
      let height = { (view: AnyView) in DrawnInk.height(of: view, .accessibility5, width: width) }
      let row = height(AnyView(VisibleText("i", font)))
      #expect(abs(height(AnyView(VisibleText(word, font))) - 2 * row) < 2, "\(font)")
    }
  }

  @Test(
    .timeLimit(.minutes(1)), arguments: [DynamicTypeSize.large, .accessibility5], [LegibilityWeight.regular, .bold])
  func marksStayInTheirRowInTheFontsOfAPlan(_ size: DynamicTypeSize, _ weight: LegibilityWeight) throws {
    let texts = ["g\u{333}\u{323}", "A\u{365}\u{30B}", "Ế\u{301}\u{301}", "กี้", "ष्ट्रीय", "ꦏꦸ"]
    let out = try [CardFont.plan, .planHeading].flatMap { try DrawnInk.leaving(texts, $0, size, weight) }
    #expect(out.isEmpty, "\(out.count) reach another row, as \(out.prefix(12))")
  }
}
