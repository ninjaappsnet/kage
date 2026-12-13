import Foundation

/// A text file cut into rows to draw. Every line starts a numbered row; a very long line goes on in rows
/// without a number, so that no row is too long to lay out.
struct FileText: Equatable, Sendable {
  struct Row: Equatable, Sendable {
    var line: Int
    var isContinued = false
    fileprivate var bytes: Range<Int>
  }

  static let longestRow = 2_000

  let text: String
  let rows: [Row]
  let lineCount: Int

  init(_ text: String) {
    var text = text
    text.makeContiguousUTF8()
    var rows: [Row] = []
    var line = 0
    var start = 0
    text.utf8.withContiguousStorageIfAvailable { bytes in
      while start < bytes.count {
        line += 1
        let end = bytes[start...].firstIndex { $0 == Self.lineFeed || $0 == Self.carriageReturn } ?? bytes.count
        rows += Self.rows(of: line, start..<end, in: text)
        let isPair = end + 1 < bytes.count && bytes[end] == Self.carriageReturn && bytes[end + 1] == Self.lineFeed
        start = end + (isPair ? 2 : 1)
      }
    }
    self.text = text
    self.rows = rows
    lineCount = line
  }

  init?(_ data: Data) {
    guard let text = Self.decode(data) else { return nil }
    self.init(text)
  }

  subscript(row: Row) -> Substring {
    let start = text.utf8.index(text.startIndex, offsetBy: row.bytes.lowerBound)
    return text[start..<text.utf8.index(start, offsetBy: row.bytes.count)]
  }

  static func decode(_ data: Data) -> String? {
    if data.starts(with: [0xFF, 0xFE]) { return utf16(data.dropFirst(2)) { UInt16($1) << 8 | UInt16($0) } }
    if data.starts(with: [0xFE, 0xFF]) { return utf16(data.dropFirst(2)) { UInt16($0) << 8 | UInt16($1) } }
    guard !data.contains(0) else { return nil }
    return String(validating: data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data, as: UTF8.self)
  }

  private static let lineFeed = UInt8(ascii: "\n")
  private static let carriageReturn = UInt8(ascii: "\r")

  private static func utf16(_ bytes: Data, _ unit: (UInt8, UInt8) -> UInt16) -> String? {
    guard bytes.count.isMultiple(of: 2) else { return nil }
    let units = stride(from: bytes.startIndex, to: bytes.endIndex, by: 2).map { unit(bytes[$0], bytes[$0 + 1]) }
    return units.contains(0) ? nil : String(validating: units, as: UTF16.self)
  }

  private static func rows(of line: Int, _ bytes: Range<Int>, in text: String) -> [Row] {
    guard bytes.count > longestRow else { return [Row(line: line, bytes: bytes)] }
    var rows: [Row] = []
    var start = bytes.lowerBound
    while start < bytes.upperBound {
      let end = cut(after: start, before: bytes.upperBound, in: text)
      rows.append(Row(line: line, isContinued: !rows.isEmpty, bytes: start..<end))
      start = end
    }
    return rows
  }

  private static func cut(after start: Int, before end: Int, in text: String) -> Int {
    guard end - start > longestRow else { return end }
    let limit = text.utf8.index(text.startIndex, offsetBy: start + longestRow)
    let character = text.utf8.distance(
      from: text.startIndex, to: text.rangeOfComposedCharacterSequence(at: limit).lowerBound)
    if character > start { return character }
    var scalar = limit
    while scalar.samePosition(in: text.unicodeScalars) == nil { scalar = text.utf8.index(before: scalar) }
    return text.utf8.distance(from: text.startIndex, to: scalar)
  }
}
