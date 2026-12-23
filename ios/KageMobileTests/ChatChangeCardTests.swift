import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension DrawnChange {
  /// The lines and the sentences between them as a person sees them.
  var seen: [String] {
    parts.map {
      switch $0 {
      case .line(let line): "\(line.sign ?? " ") \(line.number)|\(line.drawn.words)"
      case .sentence(let words): words
      }
    }
  }

  var lines: [Line] {
    parts.compactMap { if case .line(let line) = $0 { line } else { nil } }
  }
}

extension ShownCard {
  static func shown(
    _ change: ClaudeChange, _ text: UIContentSizeCategory = .large
  ) async throws -> ShownCard {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    try await card.list([ChangeSamples.request(1, change)])
    try #require(await card.reader.finds("Allow Once") != nil, "\(card.reader.labels.prefix(30))")
    return card
  }
}

@MainActor
@Suite(.serialized)
struct ChatChangeCardTests {
  private typealias Samples = ChangeSamples

  private static let how = "Lines marked − go, lines marked + come. Lines without a mark stay."
  private static let (tab, space) = ("⇥ is a tab.", "· is a space.")

  @Test func theTitleSaysWhatBecomesOfTheFile() throws {
    #expect(DrawnChange(Samples.short).title == "Claude asks to change this file on your Mac")
    #expect(DrawnChange(Samples.long).title == "Claude asks to create this file on your Mac")
    #expect(
      DrawnChange(try Samples.shared("a file emptied")).title == "Claude asks to overwrite this file on your Mac")
  }

  @Test func theSentencesAboveTheLinesSayWhatAndHowMuchChanges() throws {
    let expected: [(ClaudeChange, [String])] = [
      (Samples.short, ["Changes 1 place.", "The file has 5 lines now and afterwards.", Self.how]),
      (
        Samples.longest,
        ["Changes 200 places. All of them are shown below.", "The file has 200 lines now and afterwards.", Self.how]
      ),
      (Samples.long, ["There is no file here yet. The new one has 150 lines, all shown below."]),
      (Samples.created([]), ["There is no file here yet. The new one is empty."]),
      (Samples.created(["one"]), ["There is no file here yet. The new one has 1 line, shown below."]),
      (
        try Samples.shared("a new file"),
        [
          "There is no file here yet. The new one has 2 lines, all shown below.", "The last line has no line end.",
        ]
      ),
      (
        Samples.endOfALine,
        ["Changes 1 place.", "The file has 1 line now and 2 afterwards.", Self.how, Self.space]
      ),
      (
        Samples.realMarks,
        ["Changes 1 place.", "The file has 3 lines now and afterwards.", Self.how, Self.tab, Self.space]
      ),
      (Samples.realMarksAlone, ["Changes 1 place.", "The file has 2 lines now and afterwards.", Self.how]),
      (
        try Samples.shared("changes near and far"),
        [
          "Replaces the whole file. It differs in 3 places, all shown below.",
          "The file has 30 lines now and 29 afterwards.", Self.how,
        ]
      ),
      (
        try Samples.shared("a file emptied"),
        [
          "Replaces the whole file. It differs in 1 place, shown below.", "The file will be empty.",
          "The file has 2 lines now and 0 afterwards.", Self.how,
        ]
      ),
      (
        Samples.filled(lacksItsEnd: true),
        [
          "Replaces the whole file. It differs in 1 place, shown below.", "The file has 0 lines now and 2 afterwards.",
          "The last line has no line end.", Self.how,
        ]
      ),
      (
        Samples.filled(lacksItsEnd: false),
        [
          "Replaces the whole file. It differs in 1 place, shown below.", "The file has 0 lines now and 2 afterwards.",
          Self.how,
        ]
      ),
    ]
    for (change, sentences) in expected { #expect(DrawnChange(change).sentences == sentences) }
  }

  @Test func theLastLineEndIsSaidOnlyWhereItMatters() {
    for (lacking, words) in [
      ((false, true), "Afterwards the last line has no line end. Now it has one."),
      ((true, false), "Afterwards the last line has a line end. Now it has none."),
      ((true, true), "The last line has no line end, now and afterwards."), ((false, false), nil),
    ] as [((Bool, Bool), String?)] {
      #expect(
        DrawnChange(Samples.lastLine(lacking: lacking)).sentences
          == ["Changes 1 place.", "The file has 2 lines now and afterwards.", words, Self.how].compactMap(\.self))
    }
    let emptied = Samples.edited(
      [[.goes(1, "one")]], (1, 0), lacking: (true, false), kind: .overwritten)
    #expect(!DrawnChange(emptied).sentences.contains { $0.contains("last line") })
  }

  @Test func everyLineStandsAtItsPlaceWithItsSignAndItsNumber() throws {
    let expected: [(ClaudeChange, [String])] = [
      (
        Samples.short,
        ["  1|import Foundation", "  2|", "− 3|let a = 1", "+ 3|let a = 2", "  4|", "  5|print(a)"]
      ),
      (
        try Samples.shared("changes near and far"),
        [
          "Line 1 stays.", "  2|old 2", "  3|old 3", "  4|old 4", "− 5|old 5", "+ 5|new 5", "  6|old 6", "  7|old 7",
          "  8|old 8", "  9|old 9", "  10|old 10", "  11|old 11", "− 12|old 12", "+ 12|new 12", "  13|old 13",
          "  14|old 14", "  15|old 15", "Lines 16 to 21 stay.", "  22|old 22", "  23|old 23", "  24|old 24",
          "− 25|old 25", "  26|old 26", "  27|old 27", "  28|old 28", "Lines 29 to 30 stay and become lines 28 to 29.",
        ]
      ),
      (
        Samples.renumbered,
        [
          "Lines 1 to 6 stay.", "  7|row 7", "  8|row 8", "  9|row 9", "+ 10|new", "+ 11|newer", "  10|row 10",
          "  11|row 11", "  12|row 12", "Lines 13 to 26 stay and become lines 15 to 28.", "  27|row 27", "  28|row 28",
          "  29|row 29", "− 30|row 30", "  31|row 31", "  32|row 32", "  33|row 33",
          "Lines 34 to 40 stay and become lines 35 to 41.",
        ]
      ),
      (
        Samples.oneStays(isRenumbered: false),
        [
          "− 1|row 1", "+ 1|new 1", "  2|row 2", "  3|row 3", "  4|row 4", "Line 5 stays.", "  6|row 6", "  7|row 7",
          "  8|row 8", "− 9|row 9", "+ 9|new 9",
        ]
      ),
      (
        Samples.oneStays(isRenumbered: true),
        [
          "− 1|row 1", "+ 1|new 1", "+ 2|newer", "  2|row 2", "  3|row 3", "  4|row 4",
          "Line 5 stays and becomes line 6.", "  6|row 6", "  7|row 7", "  8|row 8", "− 9|row 9", "+ 10|new 9",
        ]
      ),
      (
        try Samples.shared("a function put between alike ones"),
        [
          "Line 1 stays.", "  2|  one()", "  3|}", "  4|", "+ 5|func b() {", "+ 6|  two()", "+ 7|}", "+ 8|",
          "  5|func c() {", "  6|  three()", "  7|}",
        ]
      ),
    ]
    for (change, seen) in expected { #expect(DrawnChange(change).seen == seen) }
  }

  @Test func linesThatDifferOnlyInSpacesOrTabsAreNamedOnceBelowTheLowerOne() throws {
    let expected: [(ClaudeChange, [String])] = [
      (
        try Samples.shared("a tab for spaces"),
        [
          "  1|one", "  2|two", "− 3|··three", "+ 3|⇥three", "Lines − 3 and + 3 differ only in spaces or tabs.",
          "  4|four",
        ]
      ),
      (
        try Samples.shared("an indented block"),
        [
          "  1|one", "− 2|two", "− 3|three", "+ 2|··two", "+ 3|··three",
          "Lines − 2 to 3 and + 2 to 3 differ, line by line, only in spaces or tabs.", "  4|four",
        ]
      ),
      (
        try Samples.shared("Markdown with spaces at a line end"),
        [
          "  1|one", "− 2|two", "+ 2|two··", "Lines − 2 and + 2 differ only in spaces or tabs.", "+ 3|more",
        ]
      ),
      (
        try Samples.shared("spaces beside alike lines"),
        [
          "  1|a {", "  2|  b {", "  3|    c", "+ 4|····}", "  4|  }", "− 5|}",
          "Lines − 5 and + 4 differ only in spaces or tabs.",
        ]
      ),
    ]
    for (change, seen) in expected { #expect(DrawnChange(change).seen == seen) }
    #expect(DrawnChange(Samples.allPairs).seen.count == 401)
    #expect(
      DrawnChange(Samples.allPairs).seen.last
        == "Lines − 1 to 200 and + 1 to 200 differ, line by line, only in spaces or tabs.")
    let broken = DrawnChange(Samples.brokenRuns).seen
    #expect(broken.count == 399 + 133)
    #expect(broken.contains("Lines − 133 and + 265 differ only in spaces or tabs."))
  }

  @Test func theMarksAndTheSameCharactersOfTheFileDifferInShape() {
    let marked = DrawnChange(Samples.realMarks)
    #expect(marked.path.words == "/Users/someone/pro⟨U+00B7⟩ject/list.txt")
    #expect(
      marked.seen == [
        "  1|a ⟨U+00B7⟩ b ⟨U+21E5⟩ c", "  2|⇥in", "− 3|let·x··=·1", "+ 3|let·x·=·1",
        "Lines − 3 and + 3 differ only in spaces or tabs.",
      ])
    let alone = DrawnChange(Samples.realMarksAlone)
    #expect(alone.path.words == "/Users/someone/pro·ject/list.txt")
    #expect(alone.seen == ["  1|a · b ⇥ c", "− 2|x y", "+ 2|x z"])
    #expect(DrawnChange(Samples.endOfALine).seen == ["  1|one  ", "+ 2|two words··"])
    for (line, drawn, legend) in [
      ("\ta · ⇥", "⇥a · ⟨U+21E5⟩", [Self.tab]), ("a · ⇥  ", "a ⟨U+00B7⟩ ⇥··", [Self.space]),
      ("a \t ", "a·⇥·", [Self.tab, Self.space]), ("  ", "··", [Self.space]),
      ("a\u{301} \u{301}", "a\u{301} ⟨U+0301⟩", []), ("a \r", "a ⟨U+000D⟩", []),
      ("·\u{301} ", "⟨U+00B7⟩⟨U+0301⟩·", [Self.space]),
    ] {
      let change = DrawnChange(Samples.created([line]))
      #expect(change.lines.map { Array($0.drawn.words.unicodeScalars) } == [Array(drawn.unicodeScalars)])
      #expect(Array(change.sentences.dropFirst()) == legend, "\(change.sentences)")
    }
  }

  @Test func hiddenCharactersAreTheirCodesAlsoInThePath() throws {
    let path = DrawnChange(Samples.hiddenPath).path.words
    #expect(path.hasPrefix("/Users/someone/pro⟨U+202E⟩ject⟨U+200B⟩/folder/") && path.hasSuffix("/li⟨U+0009⟩st.txt"))
    let dots = Samples.edited(
      [[.comes(1, "one ")]], (0, 1), at: "/" + String(repeating: "·", count: 400), kind: .overwritten)
    let rows = DrawnChange(dots).path.rows
    #expect(rows.map(\.words).joined() == "/" + String(repeating: "⟨U+00B7⟩", count: 400))
    #expect(rows.allSatisfy { $0.words.unicodeScalars.count <= 400 })
    #expect(DrawnChange(Samples.hiddenPath).seen == ["− 1|a", "+ 1|a⟨U+200B⟩"])
    #expect(try DrawnChange(Samples.shared("hidden characters")).seen.contains("+ 2|a⟨U+202E⟩b⟨U+200B⟩c"))
  }

  /// A path has one line, whatever is in it.
  @Test func everyLineEndInThePathIsItsCode() {
    for (end, code) in LineEnds.codes {
      for (path, words) in [
        (end + "/p/a.txt", code + "/p/a.txt"), ("/p/" + end + "a.txt", "/p/" + code + "a.txt"),
        ("/p/a.txt" + end, "/p/a.txt" + code), ("/p/" + end + end + "a.txt", "/p/" + code + code + "a.txt"),
      ] {
        let drawn = DrawnChange(Samples.edited([[.comes(1, "one")]], (0, 1), at: path)).path
        #expect(drawn.words == words)
        #expect(drawn.rows.count == 1, "\(words) is broken in \(drawn.rows.count)")
      }
      let long = DrawnWords(path: String(repeating: "/folder" + end, count: 150))
      #expect(long.words == String(repeating: "/folder" + code, count: 150))
      #expect(
        long.rows.count > 1 && long.rows.map(\.endsItsLine) == long.rows.indices.map { $0 == long.rows.count - 1 })
      #expect(long.rows.dropLast().allSatisfy { $0.words.unicodeScalars.count > 390 }, "a row ends at a line end")
    }
    let beside = Samples.edited([[.comes(1, "a ")]], (0, 1), at: "/a·\nb")
    #expect(DrawnChange(beside).path.words == "/a⟨U+00B7⟩⟨U+000A⟩b")
    #expect(DrawnWords("ls\nmake").words == "ls\nmake", "a line end of a command is no break any more")
  }

  @Test func aPathWithoutALineEndIsDrawnLikeAnyOtherText() {
    var made = MadeWords(state: 11)
    for _ in 0..<500 {
      let text = "/" + made.line()
      #expect(DrawnWords(path: text) == DrawnWords(text), "\(DrawnNothing.codes(text))")
    }
  }

  @Test func voiceOverSaysWhatBecomesOfALineAndNamesTheMarks() throws {
    #expect(
      DrawnChange(Samples.realMarks).lines.map(\.read) == [
        "Stays, line 1, a ⟨U+00B7⟩ b ⟨U+21E5⟩ c", "Stays, line 2, tab in",
        "Goes, line 3, let space x space space = space 1", "Comes, line 3, let space x space = space 1",
      ])
    #expect(
      DrawnChange(Samples.short).lines.map(\.read).prefix(3) == [
        "Stays, line 1, import Foundation", "Stays, line 2", "Goes, line 3, let a = 1",
      ])
    #expect(DrawnChange(Samples.endOfALine).lines.last?.read == "Comes, line 2, two words space space")
  }

  /// Every line of the file before and after is either drawn or in exactly one range that stays, and each pair that
  /// differs in spaces is named once.
  @Test func everyLineIsAccountedFor() throws {
    #expect(Samples.shared.count == 18)
    for (name, change) in Samples.shared + Samples.own {
      let drawn = DrawnChange(change)
      var (before, after) = ([Int](), [Int]())
      for (line, row) in zip(drawn.lines, change.hunks.joined()) {
        #expect(line.number == row.before ?? row.after)
        #expect(line.sign == (row.after == nil ? "−" : row.before == nil ? "+" : nil), "\(name)")
        before += [row.before].compactMap(\.self)
        after += [row.after].compactMap(\.self)
      }
      #expect(drawn.lines.count == change.hunks.joined().count)
      var (goes, comes) = ([Int](), [Int]())
      for case .sentence(let words) in drawn.parts {
        let numbers = words.split { !$0.isNumber }.compactMap { Int($0) }
        if words.contains("differ") {
          let half = numbers.count / 2
          goes += try #require(numbers.first)...numbers[half - 1]
          comes += numbers[half]...numbers[numbers.count - 1]
        } else {
          let isRange = words.hasPrefix("Lines")
          let own = try #require(numbers.first)...numbers[isRange ? 1 : 0]
          before += own
          after += words.contains("become") ? numbers[isRange ? 2 : 1]...numbers[numbers.count - 1] : own
        }
      }
      #expect(before.sorted() == Array(0..<change.lineCount.before).map { $0 + 1 }, "\(name): \(before)")
      #expect(after.sorted() == Array(0..<change.lineCount.after).map { $0 + 1 }, "\(name): \(after)")
      #expect(goes == change.blankDifferences.map(\.goes) && comes == change.blankDifferences.map(\.comes), "\(name)")
    }
  }

  @Test func theDrawnPiecesAreTheWholeLineAndEachIsShort() throws {
    let lines = [
      String(repeating: "\t", count: 5_000), String(repeating: " ", count: 1_300),
      String(repeating: "W", count: 32_000),
      String(repeating: "word ", count: 900), String(repeating: "a\u{301}\u{302}", count: 700) + " ",
      String(repeating: "·⇥", count: 700) + "\t ", "a" + String(repeating: "\u{200D}", count: 3_000) + "END",
    ]
    for line in lines {
      let rows = try #require(DrawnChange(Samples.created([line])).lines.first).drawn.rows
      #expect(rows.count > 1 && rows.map(\.endsItsLine) == rows.indices.map { $0 == rows.count - 1 })
      #expect(rows.allSatisfy { $0.words.unicodeScalars.count <= 400 && !$0.pieces.isEmpty })
      var back = rows.map(\.words).joined()
      for (drawn, real) in [
        ("⇥", "\t"), ("·", " "), ("⟨U+00B7⟩", "·"), ("⟨U+21E5⟩", "⇥"), ("⟨U+200D⟩", "\u{200D}"),
      ] {
        back = back.replacing(drawn, with: real)
      }
      #expect(back.unicodeScalars.elementsEqual(line.unicodeScalars), "\(line.prefix(12))")
    }
    let long = Samples.created([String(repeating: "word ", count: 900) + "END"])
    let words = try #require(DrawnChange(long).lines.first).drawn.rows
    #expect(words.dropLast().allSatisfy { $0.words.hasSuffix("word ") }, "a word is drawn in two parts")
  }
}
