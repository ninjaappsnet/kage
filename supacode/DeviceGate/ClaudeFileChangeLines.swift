import CryptoKit
import Foundation

private nonisolated struct Line {
  private static let lineEnd = UInt8(ascii: "\n")

  var bytes: ArraySlice<UInt8>
  var text: String

  init?(_ bytes: ArraySlice<UInt8>) {
    guard let text = String(validating: bytes.last == Self.lineEnd ? bytes.dropLast() : bytes, as: UTF8.self)
    else { return nil }
    (self.bytes, self.text) = (bytes, text)
  }

  var hasItsEnd: Bool { bytes.last == Self.lineEnd }
  var withoutBlanks: [UInt8] { text.utf8.filter { $0 != UInt8(ascii: " ") && $0 != UInt8(ascii: "\t") } }

  static func all(_ text: [UInt8]) throws(ClaudeFileChange.Silence) -> [Line] {
    var lines: [Line] = []
    var start = 0
    while start < text.count {
      let end = text[start...].firstIndex(of: lineEnd).map { $0 + 1 } ?? text.count
      guard let line = Line(text[start..<end]) else { throw .notPlainText }
      lines.append(line)
      start = end
    }
    return lines
  }
}

nonisolated extension ClaudeFileChange {
  /// A stretch of lines that go, with those that come in their place. Counts from 0.
  private struct Stretch {
    var old: Range<Int>
    var new: Range<Int>
  }

  /// Of an Edit `places` says how often the old text stands in the file, of a Write it is nil.
  init(place: String, old: [UInt8]?, new: [UInt8], places: Int?) throws(Silence) {
    let (before, after) = (try Line.all(old ?? []), try Line.all(new))
    guard let matches = ClaudeLineDiff.matches(before.map(\.bytes), after.map(\.bytes), most: Self.mostRows) else {
      throw .tooLong
    }
    let stretches = Self.stretches(between: matches, before.count, after.count)
    let hunks = Self.hunks(stretches, before, after)
    let rows = hunks.joined()
    guard rows.count <= Self.mostRows, rows.reduce(place.utf8.count, { $0 + $1.length }) <= Self.longestDrawn
    else { throw .tooLong }
    self.init(
      place: place, kind: old == nil ? .created : places == nil ? .overwritten : .edited,
      places: places ?? stretches.count, lineCount: Sides(before: before.count, after: after.count),
      lacksLastLineEnd: Sides(before: Self.lacksLastLineEnd(before), after: Self.lacksLastLineEnd(after)),
      hunks: hunks.map { $0.map(\.row) }, stays: Self.stays(matches),
      blankDifferences: Self.blankDifferences(stretches, hunks.map { $0.map(\.row) }, before, after),
      mark: old.map { Data(SHA256.hash(data: $0)) })
  }

  private static func lacksLastLineEnd(_ lines: [Line]) -> Bool {
    lines.last?.hasItsEnd == false
  }

  private static func stretches(between matches: [ClaudeLineDiff.Match], _ old: Int, _ new: Int) -> [Stretch] {
    var stretches: [Stretch] = []
    var (nextOld, nextNew) = (0, 0)
    for match in matches + [ClaudeLineDiff.Match(old: old, new: new, count: 0)] {
      if match.old > nextOld || match.new > nextNew {
        stretches.append(Stretch(old: nextOld..<match.old, new: nextNew..<match.new))
      }
      (nextOld, nextNew) = (match.old + match.count, match.new + match.count)
    }
    return stretches
  }

  private static func stays(_ matches: [ClaudeLineDiff.Match]) -> [Stay] {
    var stays: [Stay] = []
    for match in matches {
      let (old, new) = (match.old + 1...match.old + match.count, match.new + 1...match.new + match.count)
      if let last = stays.last, last.before.upperBound + 1 == old.lowerBound,
        last.after.upperBound + 1 == new.lowerBound
      {
        stays[stays.count - 1] = Stay(
          before: last.before.lowerBound...old.upperBound, after: last.after.lowerBound...new.upperBound)
      } else {
        stays.append(Stay(before: old, after: new))
      }
    }
    return stays
  }

  private static func hunks(
    _ stretches: [Stretch], _ before: [Line], _ after: [Line]
  ) -> [[(row: Row, length: Int)]] {
    func staying(_ range: Range<Int>, _ shift: Int) -> [(row: Row, length: Int)] {
      range.map { (.stays(before: $0 + 1, after: $0 + shift + 1, before[$0].text), before[$0].bytes.count) }
    }
    var hunks: [[(row: Row, length: Int)]] = []
    for (index, stretch) in stretches.enumerated() {
      let previous = index > 0 ? stretches[index - 1].old.upperBound : 0
      let next = index + 1 < stretches.count ? stretches[index + 1].old.lowerBound : before.count
      let continues = index > 0 && stretch.old.lowerBound - previous <= 2 * linesAround
      let isContinued = index + 1 < stretches.count && next - stretch.old.upperBound <= 2 * linesAround
      let first = continues ? previous : max(previous, stretch.old.lowerBound - linesAround)
      var rows = staying(first..<stretch.old.lowerBound, stretch.new.lowerBound - stretch.old.lowerBound)
      rows += stretch.old.map { (.goes($0 + 1, before[$0].text), before[$0].bytes.count) }
      rows += stretch.new.map { (.comes($0 + 1, after[$0].text), after[$0].bytes.count) }
      if !isContinued {
        rows += staying(
          stretch.old.upperBound..<min(next, stretch.old.upperBound + linesAround),
          stretch.new.upperBound - stretch.old.upperBound)
      }
      if continues { hunks[hunks.count - 1] += rows } else { hunks.append(rows) }
    }
    return hunks
  }

  /// First the lines that face each other in a stretch, then those of one hunk, then those of the whole change.
  private static func blankDifferences(
    _ stretches: [Stretch], _ hunks: [[Row]], _ before: [Line], _ after: [Line]
  ) -> [BlankDifference] {
    var differences = stretches.flatMap { blankDifferences($0, before, after) }
    var (gone, come) = (Set(differences.map(\.goes)), Set(differences.map(\.comes)))
    for rows in hunks + [Array(hunks.joined())] {
      for case .goes(let goes, let old) in rows where !gone.contains(goes) {
        let words = before[goes - 1].withoutBlanks
        let partner = rows.lazy.compactMap { row -> Int? in
          guard case .comes(let comes, let new) = row, !come.contains(comes), !old.utf8.elementsEqual(new.utf8),
            words == after[comes - 1].withoutBlanks
          else { return nil }
          return comes
        }.first
        guard let partner else { continue }
        gone.insert(goes)
        come.insert(partner)
        differences.append(BlankDifference(goes: goes, comes: partner))
      }
    }
    return differences.sorted { $0.goes < $1.goes }
  }

  private static func blankDifferences(
    _ stretch: Stretch, _ before: [Line], _ after: [Line]
  ) -> [BlankDifference] {
    let alike = ClaudeLineDiff.matches(
      before[stretch.old].map(\.withoutBlanks), after[stretch.new].map(\.withoutBlanks), most: mostRows)
    return (alike ?? []).flatMap { match in (0..<match.count).map { (match.old + $0, match.new + $0) } }
      .map { (stretch.old.lowerBound + $0, stretch.new.lowerBound + $1) }
      .filter { !before[$0].text.utf8.elementsEqual(after[$1].text.utf8) }
      .map { BlankDifference(goes: $0 + 1, comes: $1 + 1) }
  }
}
