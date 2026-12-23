import Foundation

@testable import KageMobileKit

/// Made-up file changes as Kage works them out.
enum ChangeSamples {
  typealias Row = ClaudeChange.Row
  typealias Stay = ClaudeChange.Stay

  static let place = "/Users/someone/project/list.txt"
  static let title = "Claude asks to change this file on your Mac"

  static func request(_ number: Int, _ change: ClaudeChange = short) -> ClaudeRequest {
    ClaudeRequest(id: AnswerSamples.request(number).id, change: change)
  }

  static func edited(
    _ hunks: [[Row]], _ lines: (Int, Int), _ stays: [Stay] = [], places: Int = 1, at place: String = place,
    lacking: (Bool, Bool) = (false, false), blanks: [(Int, Int)] = [], kind: ClaudeChange.Kind = .edited
  ) -> ClaudeChange {
    ClaudeChange(
      place: place, kind: kind, places: places, lineCount: .init(before: lines.0, after: lines.1),
      lacksLastLineEnd: .init(before: lacking.0, after: lacking.1), hunks: hunks, stays: stays,
      blankDifferences: blanks.map { .init(goes: $0.0, comes: $0.1) })
  }

  static func created(_ lines: [String], lacksItsEnd: Bool = false) -> ClaudeChange {
    let rows = lines.enumerated().map { Row.comes($0.offset + 1, $0.element) }
    return edited(rows.isEmpty ? [] : [rows], (0, lines.count), lacking: (false, lacksItsEnd), kind: .created)
  }

  static func stay(_ before: ClosedRange<Int>, _ after: ClosedRange<Int>) -> Stay { Stay(before: before, after: after) }

  private static func staying(_ before: ClosedRange<Int>, shift: Int = 0) -> [Row] {
    before.map { .stays(before: $0, after: $0 + shift, "row \($0)") }
  }

  static let short = edited(
    [
      [
        .stays(before: 1, after: 1, "import Foundation"), .stays(before: 2, after: 2, ""), .goes(3, "let a = 1"),
        .comes(3, "let a = 2"), .stays(before: 4, after: 4, ""), .stays(before: 5, after: 5, "print(a)"),
      ]
    ], (5, 5), [stay(1...2, 1...2), stay(4...5, 4...5)])

  static let long = created((1...150).map { "step \($0)" })

  static let longest = edited(
    [(1...200).map { .goes($0, "old \($0)") } + (1...200).map { .comes($0, "new \($0)") }], (200, 200), places: 200)

  static let oneLongLine = created([String(repeating: "W", count: 32_000)])

  static let allPairs = edited(
    [(1...200).map { .goes($0, "row \($0)") } + (1...200).map { .comes($0, "    row \($0)") }], (200, 200), places: 200,
    blanks: (1...200).map { ($0, $0) })

  /// No two pairs follow each other on both sides, so each has its own sentence.
  static let brokenRuns = edited(
    [
      (1...133).map { .goes($0, "row \($0)") }
        + (1...133).flatMap { [Row.comes(2 * $0 - 1, " row \($0)"), .comes(2 * $0, "more")] }
    ], (133, 266), blanks: (1...133).map { ($0, 2 * $0 - 1) })

  static let endOfALine = edited(
    [[.stays(before: 1, after: 1, "one  "), .comes(2, "two words  ")]], (1, 2), [stay(1...1, 1...1)])

  static let realMarks = edited(
    [
      [
        .stays(before: 1, after: 1, "a · b ⇥ c"), .stays(before: 2, after: 2, "\tin"), .goes(3, "let x  = 1"),
        .comes(3, "let x = 1"),
      ]
    ], (3, 3), [stay(1...2, 1...2)], at: "/Users/someone/pro·ject/list.txt", blanks: [(3, 3)])

  static let realMarksAlone = edited(
    [[.stays(before: 1, after: 1, "a · b ⇥ c"), .goes(2, "x y"), .comes(2, "x z")]], (2, 2), [stay(1...1, 1...1)],
    at: "/Users/someone/pro·ject/list.txt")

  static let hiddenPath = edited(
    [[.goes(1, "a"), .comes(1, "a\u{200B}")]], (1, 1),
    at: "/Users/someone/pro\u{202E}ject\u{200B}/" + String(repeating: "folder/", count: 36) + "li\tst.txt")

  static func lastLine(lacking: (Bool, Bool)) -> ClaudeChange {
    edited(
      [[.stays(before: 1, after: 1, "one"), .goes(2, "two"), .comes(2, "2")]], (2, 2), [stay(1...1, 1...1)],
      lacking: lacking)
  }

  static func filled(lacksItsEnd: Bool) -> ClaudeChange {
    edited(
      [[.comes(1, "one"), .comes(2, "two")]], (0, 2), lacking: (false, lacksItsEnd), kind: .overwritten)
  }

  /// Two lines come at line 10 and line 30 goes.
  static let renumbered = edited(
    [
      staying(7...9) + [.comes(10, "new"), .comes(11, "newer")] + staying(10...12, shift: 2),
      staying(27...29, shift: 2) + [.goes(30, "row 30")] + staying(31...33, shift: 1),
    ], (40, 41), [stay(1...9, 1...9), stay(10...29, 12...31), stay(31...40, 32...41)], places: 2)

  /// One line between the two changes isn't drawn.
  static func oneStays(isRenumbered: Bool) -> ClaudeChange {
    let shift = isRenumbered ? 1 : 0
    let first: [Row] = [.goes(1, "row 1"), .comes(1, "new 1")] + (isRenumbered ? [.comes(2, "newer")] : [])
    return edited(
      [
        first + staying(2...4, shift: shift),
        staying(6...8, shift: shift) + [.goes(9, "row 9"), .comes(9 + shift, "new 9")],
      ], (9, 9 + shift), [stay(2...8, (2 + shift)...(8 + shift))], places: 2)
  }

  /// scripts/claude-changes/cases.json, which Kage's own changes are tested against.
  static let shared: [(name: String, change: ClaudeChange)] = {
    struct Case: Decodable {
      struct Line: Decodable {
        var row: Row

        init(from decoder: any Decoder) throws {
          var values = try decoder.unkeyedContainer()
          let (kind, number) = (try values.decode(String.self), try values.decode(Int.self))
          switch kind {
          case "goes": row = .goes(number, try values.decode(String.self))
          case "comes": row = .comes(number, try values.decode(String.self))
          default: row = .stays(before: number, after: try values.decode(Int.self), try values.decode(String.self))
          }
        }
      }

      var name: String
      var kind: ClaudeChange.Kind
      var places: Int
      var lineCount: [Int]
      var lacksLastLineEnd: [Bool]
      var hunks: [[Line]]
      var stays: [[Int]]
      var blankDifferences: [[Int]]
    }
    let root = (0..<4).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let file = root.appending(path: "scripts/claude-changes/cases.json")
    let cases = (try? JSONDecoder().decode([Case].self, from: Data(contentsOf: file))) ?? []
    return cases.map { one in
      let change = edited(
        one.hunks.map { $0.map(\.row) }, (one.lineCount[0], one.lineCount[1]),
        one.stays.map { stay($0[0]...$0[1], $0[2]...$0[3]) }, places: one.places,
        lacking: (one.lacksLastLineEnd[0], one.lacksLastLineEnd[1]),
        blanks: one.blankDifferences.map { ($0[0], $0[1]) }, kind: one.kind)
      return (one.name, change)
    }
  }()

  static func shared(_ name: String) throws -> ClaudeChange {
    guard let one = shared.first(where: { $0.name == name }) else { throw CocoaError(.fileNoSuchFile) }
    return one.change
  }

  static let own: [(name: String, change: ClaudeChange)] = [
    ("short", short), ("long", long), ("longest", longest), ("one long line", oneLongLine), ("all pairs", allPairs),
    ("broken runs", brokenRuns), ("the end of a line", endOfALine), ("real marks", realMarks),
    ("real marks alone", realMarksAlone), ("hidden path", hiddenPath),
    ("the end goes", lastLine(lacking: (false, true))),
    ("the end comes", lastLine(lacking: (true, false))), ("no end", lastLine(lacking: (true, true))),
    ("filled", filled(lacksItsEnd: true)), ("renumbered", renumbered), ("one stays", oneStays(isRenumbered: false)),
    ("one stays and moves", oneStays(isRenumbered: true)), ("empty", created([])),
    ("one line", created(["one"], lacksItsEnd: true)),
  ]
}
