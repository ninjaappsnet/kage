import Foundation

struct TerminalRGB: Hashable, Sendable {
  var red: UInt8
  var green: UInt8
  var blue: UInt8
}

enum TerminalColor: Hashable, Sendable {
  case standard
  case palette(UInt8)
  case rgb(TerminalRGB)
}

struct TerminalStyle: Hashable, Sendable {
  struct Traits: OptionSet, Hashable, Sendable {
    let rawValue: UInt8

    static let bold = Traits(rawValue: 1)
    static let dim = Traits(rawValue: 2)
    static let italic = Traits(rawValue: 4)
    static let inverse = Traits(rawValue: 8)
    static let invisible = Traits(rawValue: 16)
    static let strikethrough = Traits(rawValue: 32)
  }

  enum Underline: Int32, Sendable {
    case none, single, double, curly, dotted, dashed
  }

  var foreground = TerminalColor.standard
  var background = TerminalColor.standard
  var underlineColor = TerminalColor.standard
  var traits: Traits = []
  var underline = Underline.none
}

struct TerminalCell: Hashable, Sendable {
  enum Width: Sendable {
    case narrow
    case wide
    case coveredByWide
  }

  static let blank = TerminalCell()

  var text = ""
  var width = Width.narrow
  var style = TerminalStyle()
}

struct TerminalLine: Hashable, Sendable {
  var cells: [TerminalCell]

  var text: String {
    let text = cells.reduce(into: "") { text, cell in
      guard cell.width != .coveredByWide else { return }
      text += cell.text.isEmpty ? " " : cell.text
    }
    return String(text.reversed().drop { $0 == " " }.reversed())
  }
}

struct TerminalCursor: Hashable, Sendable {
  enum Shape: Sendable {
    case bar
    case block
    case underline
    case hollowBlock
  }

  var row: Int
  var column: Int
  var shape: Shape
}

/// The part of a session a view shows: at least the session's own rows, more when the view has room for history.
struct TerminalWindow: Hashable, Sendable {
  static let sessionRows = TerminalWindow(height: 0)

  var height: Int
  /// The history row at the top, or nil to stay with the newest output.
  var top: Int?
}

/// What a terminal shows at one moment. Rows count from the start of the history.
struct TerminalPicture: Equatable, Sendable {
  static let empty = TerminalPicture()

  var terminal = 0
  var columns = 0
  var sessionRows = 0
  var totalRows = 0
  var firstRow = 0
  var lines: [TerminalLine] = []
  var versions: [Int] = []
  var cursor: TerminalCursor?
  var palette: [TerminalRGB] = []

  func text(ofRows rows: Range<Int>) -> String {
    let shown = rows.clamped(to: firstRow..<firstRow + lines.count)
    return shown.map { lines[$0 - firstRow].text }.joined(separator: "\n")
  }

  func linesChanged(since earlier: TerminalPicture) -> IndexSet {
    let all = IndexSet(lines.indices)
    guard terminal == earlier.terminal, columns == earlier.columns, firstRow == earlier.firstRow,
      lines.count == earlier.lines.count, palette == earlier.palette
    else { return all }
    var changed = all.filteredIndexSet { versions[$0] != earlier.versions[$0] }
    if cursor != earlier.cursor {
      changed.formUnion(IndexSet([cursor, earlier.cursor].compactMap { $0.map { $0.row - firstRow } }))
    }
    return changed.intersection(all)
  }
}
