import Foundation

/// What the card of a file change says, from its title to its last line.
struct DrawnChange: Equatable {
  struct Line: Equatable {
    /// Nil for a line that stays.
    var sign: String?
    var number: Int
    var drawn: DrawnWords
    /// What VoiceOver says.
    var read: String
  }

  enum Part: Equatable {
    case line(Line)
    case sentence(String)
  }

  let title: String
  let path: DrawnWords
  /// Between the path and the lines.
  let sentences: [String]
  let parts: [Part]

  init(_ change: ClaudeChange) {
    let marks = BlankMarks(change)
    title = ChatChangeWords.title(change.kind)
    path = DrawnWords(change.place, lookalikes: marks.lookalikes)
    sentences = ChatChangeWords.sentences(about: change) + marks.legend
    parts = Self.parts(of: change, marks)
  }

  private static func parts(of change: ClaudeChange, _ marks: BlankMarks) -> [Part] {
    let differences = ChatChangeWords.blankDifferences(in: change)
    var hidden = undrawn(of: change)[...]
    var (parts, index) = ([Part](), 0)
    for hunk in change.hunks {
      while let stay = hidden.first, stay.stands(before: hunk) {
        parts.append(.sentence(ChatChangeWords.stays(stay)))
        hidden.removeFirst()
      }
      for row in hunk {
        parts.append(.line(Line(row, marks)))
        parts += (differences[index] ?? []).map(Part.sentence)
        index += 1
      }
    }
    return parts + hidden.map { .sentence(ChatChangeWords.stays($0)) }
  }

  /// The ranges that stay without the lines of them that stand around a change.
  private static func undrawn(of change: ClaudeChange) -> [ClaudeChange.Stay] {
    let drawn = change.hunks.joined().compactMap { $0.after == nil ? nil : $0.before }
    return change.stays.flatMap { stay in
      let shift = stay.after.lowerBound - stay.before.lowerBound
      var (ranges, next) = ([ClosedRange<Int>](), stay.before.lowerBound)
      for number in drawn where stay.before.contains(number) {
        if number > next { ranges.append(next...number - 1) }
        next = number + 1
      }
      if next <= stay.before.upperBound { ranges.append(next...stay.before.upperBound) }
      return ranges.map { range in
        ClaudeChange.Stay(before: range, after: range.lowerBound + shift...range.upperBound + shift)
      }
    }
  }
}

extension ClaudeChange.Stay {
  fileprivate func stands(before hunk: [ClaudeChange.Row]) -> Bool {
    if let first = hunk.lazy.compactMap(\.before).first { return before.lowerBound < first }
    return hunk.lazy.compactMap(\.after).first.map { after.lowerBound < $0 } ?? false
  }
}

extension DrawnChange.Line {
  fileprivate init(_ row: ClaudeChange.Row, _ marks: BlankMarks) {
    let scalars = marks.drawn(row)
    let becomes: String
    switch row {
    case .goes(let line, _): (sign, number, becomes) = ("−", line, "Goes")
    case .comes(let line, _): (sign, number, becomes) = ("+", line, "Comes")
    case .stays(let line, _, _): (sign, number, becomes) = (nil, line, "Stays")
    }
    drawn = DrawnWords(line: scalars)
    read = (["\(becomes), line \(number)"] + [Self.read(scalars)].filter { !$0.isEmpty }).joined(separator: ", ")
  }

  private static func read(_ scalars: [DrawnScalars.Drawn]) -> String {
    var words: [String] = []
    var isInAWord = false
    for scalar in scalars {
      if let blank = scalar.blank {
        words.append(blank == .tab ? "tab" : "space")
      } else if isInAWord {
        words[words.count - 1].unicodeScalars.append(contentsOf: scalar.text.unicodeScalars)
      } else {
        words.append(scalar.text)
      }
      isInAWord = scalar.blank == nil
    }
    return words.joined(separator: " ")
  }
}

/// The spaces and tabs a card draws as marks. While it draws a mark, the same character of the file is drawn as its
/// code, so the two differ in shape.
private struct BlankMarks {
  private let (goes, comes): (Set<Int>, Set<Int>)
  private var drawsTabs = false
  private var drawsSpaces = false

  init(_ change: ClaudeChange) {
    goes = Set(change.blankDifferences.map(\.goes))
    comes = Set(change.blankDifferences.map(\.comes))
    for row in change.hunks.joined() {
      drawsTabs = drawsTabs || row.text.unicodeScalars.contains("\t")
      drawsSpaces = drawsSpaces || row.text.unicodeScalars.dropFirst(firstMarkedSpace(of: row)).contains(" ")
    }
  }

  var lookalikes: Set<Unicode.Scalar> {
    Set([drawsTabs ? DrawnScalars.Blank.tab : nil, drawsSpaces ? .space : nil].compactMap { $0?.mark })
  }

  var legend: [String] {
    [
      drawsTabs ? "\(DrawnScalars.Blank.tab.mark) is a tab." : nil,
      drawsSpaces ? "\(DrawnScalars.Blank.space.mark) is a space." : nil,
    ]
    .compactMap(\.self)
  }

  func drawn(_ row: ClaudeChange.Row) -> [DrawnScalars.Drawn] {
    let first = firstMarkedSpace(of: row)
    let drawn = DrawnScalars(row.text[...], lookalikes: lookalikes)
    return zip(row.text.unicodeScalars, drawn).enumerated().map { index, one in
      switch one.0 {
      case "\t": .init(.tab)
      case " " where index >= first: .init(.space)
      default: one.1
      }
    }
  }

  /// All of a line that differs only in them, else those at the end of a line that goes or comes.
  private func firstMarkedSpace(of row: ClaudeChange.Row) -> Int {
    let isNamed =
      switch row {
      case .goes(let line, _): goes.contains(line)
      case .comes(let line, _): comes.contains(line)
      case .stays: false
      }
    let scalars = row.text.unicodeScalars
    if isNamed { return 0 }
    if row.before != nil, row.after != nil { return scalars.count }
    return scalars.count - scalars.reversed().prefix { $0 == " " || $0 == "\t" }.count
  }
}

enum ChatChangeWords {
  static let file = "File"
  static let dropped =
    "Your Allow Once wasn't passed on: the file changed after this was shown. Claude wasn't told anything. "
    + "If it still asks, answer in the terminal."
  static let unknown = "It isn't known whether the answer arrived. If Claude still asks, answer in the terminal."
  private static let howToRead = "Lines marked − go, lines marked + come. Lines without a mark stay."

  static func title(_ kind: ClaudeChange.Kind) -> String {
    switch kind {
    case .edited: "Claude asks to change this file on your Mac"
    case .created: "Claude asks to create this file on your Mac"
    case .overwritten: "Claude asks to overwrite this file on your Mac"
    }
  }

  static func sentences(about change: ClaudeChange) -> [String] {
    let isEmptied = change.kind == .overwritten && change.lineCount.after == 0
    let isNew = change.kind == .created
    return [
      extent(of: change), isEmptied ? "The file will be empty." : nil, isNew ? nil : lineCount(change.lineCount),
      lastLineEnd(of: change), isNew ? nil : howToRead,
    ]
    .compactMap(\.self)
  }

  private static func extent(of change: ClaudeChange) -> String {
    let isOne = change.places == 1
    switch change.kind {
    case .edited:
      return isOne ? "Changes 1 place." : "Changes \(change.places) places. All of them are shown below."
    case .overwritten:
      return "Replaces the whole file. It differs in "
        + (isOne ? "1 place, shown below." : "\(change.places) places, all shown below.")
    case .created:
      let new =
        switch change.lineCount.after {
        case 0: "is empty."
        case 1: "has 1 line, shown below."
        default: "has \(change.lineCount.after) lines, all shown below."
        }
      return "There is no file here yet. The new one " + new
    }
  }

  private static func lineCount(_ count: ClaudeChange.Sides<Int>) -> String {
    let now = "The file has \(count.before) line\(count.before == 1 ? "" : "s") now and "
    return now + (count.before == count.after ? "afterwards." : "\(count.after) afterwards.")
  }

  /// Said only of a side that has lines.
  private static func lastLineEnd(of change: ClaudeChange) -> String? {
    guard change.lineCount.after > 0 else { return nil }
    let lacks = change.lacksLastLineEnd
    if change.lineCount.before == 0 { return lacks.after ? "The last line has no line end." : nil }
    switch (lacks.before, lacks.after) {
    case (false, true): return "Afterwards the last line has no line end. Now it has one."
    case (true, false): return "Afterwards the last line has a line end. Now it has none."
    case (true, true): return "The last line has no line end, now and afterwards."
    case (false, false): return nil
    }
  }

  static func stays(_ stay: ClaudeChange.Stay) -> String {
    let isOne = stay.before.count == 1
    let becomes = stay.before == stay.after ? "" : isOne ? " and becomes" : " and become"
    let after = stay.before == stay.after ? "" : " " + lines(stay.after)
    let name = lines(stay.before)
    return name.prefix(1).uppercased() + name.dropFirst() + (isOne ? " stays" : " stay") + becomes + after + "."
  }

  private static func lines(_ range: ClosedRange<Int>) -> String {
    range.count == 1 ? "line \(range.lowerBound)" : "lines \(range.lowerBound) to \(range.upperBound)"
  }

  /// The sentences about lines that differ only in spaces or tabs, by the drawn row each stands below. Pairs that
  /// follow each other on both sides share one.
  static func blankDifferences(in change: ClaudeChange) -> [Int: [String]] {
    var runs: [[ClaudeChange.BlankDifference]] = []
    for pair in change.blankDifferences {
      if let last = runs.last?.last, last.goes + 1 == pair.goes, last.comes + 1 == pair.comes {
        runs[runs.count - 1].append(pair)
      } else {
        runs.append([pair])
      }
    }
    let rows = Array(change.hunks.joined())
    var (goes, comes) = ([Int: Int](), [Int: Int]())
    for (index, row) in rows.enumerated() {
      if row.after == nil, let line = row.before { goes[line] = index }
      if row.before == nil, let line = row.after { comes[line] = index }
    }
    return runs.reduce(into: [:]) { sentences, run in
      let lowest = run.flatMap { [goes[$0.goes], comes[$0.comes]] }.compactMap(\.self).max()
      sentences[lowest ?? rows.count - 1, default: []].append(sentence(about: run))
    }
  }

  private static func sentence(about run: [ClaudeChange.BlankDifference]) -> String {
    let (first, last) = (run[0], run[run.count - 1])
    guard run.count > 1 else {
      return "Lines − \(first.goes) and + \(first.comes) differ only in spaces or tabs."
    }
    return "Lines − \(first.goes) to \(last.goes) and + \(first.comes) to \(last.comes) differ, line by line, "
      + "only in spaces or tabs."
  }
}
