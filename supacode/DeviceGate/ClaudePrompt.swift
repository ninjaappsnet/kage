import Foundation

/// Claude Code's prompt as the text of its screen shows it, measured on 2.1.353: it stands between two lines that begin
/// with ──, its first row begins with ❯, in shell mode with !, every other one with two spaces. Of a prompt taller than
/// the screen only the end is in sight.
nonisolated struct ClaudePrompt: Equatable, Sendable {
  nonisolated enum Mode: Equatable, Sendable {
    case words
    case shell
  }

  nonisolated enum SetAside: Equatable, Sendable {
    case nothing
    case draft
    /// An open list stands where the screen would say it.
    case hidden
  }

  var rows: [String]
  var isWhole: Bool
  /// nil when neither the first row nor the one under the prompt says it, or when they disagree.
  var mode: Mode?
  var setAside: SetAside
  /// Claude's own grey words in an empty prompt. Only a styled screen tells them apart.
  var isSuggestion = false
  /// Only a styled screen says where the cursor is.
  var cursorIsAfterWhiteSpace = false
}

nonisolated extension ClaudePrompt {
  private static let line = "──"
  private static let lineOverHiddenRows = "─── ↑"
  private static let marker: Unicode.Scalar = "❯"
  private static let shellMarker: Unicode.Scalar = "!"
  private static let indent: [Unicode.Scalar] = [" ", " "]
  private static let sign = "draft stashed"
  private static let hints = ["ctrl+y to paste", "esc again to clear", "/effort", "draft restored"]

  init?(screen: String) {
    let styled = screen.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    let lines = styled.map(Self.plain)
    guard let end = lines.lastIndex(where: { $0.hasPrefix(Self.line) }) else { return nil }
    let under = Self.mode(under: lines[(end + 1)...])
    var rows: [String] = []
    var first: Unicode.Scalar?
    var top = end
    while top > 0, first == nil, !lines[top - 1].hasPrefix(Self.line) {
      top -= 1
      let row = lines[top].unicodeScalars
      if let start = row.first, start == Self.marker || start == Self.shellMarker,
        top == 0 || lines[top - 1].hasPrefix(Self.line)
      {
        first = start
        let text = row.dropFirst()
        rows.insert(String(text.first?.properties.isWhitespace == true ? text.dropFirst() : text), at: 0)
      } else {
        guard row.isEmpty || row.starts(with: Self.indent) else { return nil }
        rows.insert(String(row.dropFirst(Self.indent.count)), at: 0)
      }
    }
    let upperLine = top > 0 ? lines[top - 1] : nil
    let hidesRows = upperLine?.hasPrefix(Self.lineOverHiddenRows) ?? (first == nil)
    guard first != nil || hidesRows else { return nil }
    self.rows = rows
    isWhole = first != nil && !hidesRows
    mode =
      switch first {
      case nil: under
      case Self.shellMarker: under == .words ? nil : .shell
      default: under == .shell ? nil : hidesRows ? under : .words
      }
    isSuggestion = first != nil && Self.isSuggestion(styled[top])
    cursorIsAfterWhiteSpace =
      Self.cursor(in: screen).map { place in
        let row = place.row - 1 - top
        return rows.indices.contains(row) && rows[row].unicodeScalars.allSatisfy(\.properties.isWhitespace)
          && place.column - 1 > Self.indent.count
      } ?? false
    let above = top > 1 ? lines[top - 2].trimmingCharacters(in: .whitespaces) : ""
    let below = lines[(end + 1)...]
    if above.contains(Self.sign) || below.contains(where: { $0.contains(Self.sign) }) {
      setAside = .draft
    } else {
      let hasNoListAbove = above.isEmpty || Self.hints.contains { above.contains($0) }
      let hasNoListBelow = under != nil || below.contains { $0.hasPrefix("  paste again to expand") }
      setAside = hasNoListAbove && hasNoListBelow && mode != nil ? .nothing : .hidden
    }
  }

  private static func mode(under rows: ArraySlice<String>) -> Mode? {
    if rows.contains(where: { $0.hasPrefix("  ! for shell mode") }) { return .shell }
    return rows.contains { $0.hasPrefix("  ⏸ ") || $0.hasPrefix("  ⏵⏵ ") } ? .words : nil
  }

  private static func plain(_ line: Substring) -> String {
    let text = line.contains("\u{1B}") ? String(line).replacing(style, with: "") : String(line)
    guard let last = text.unicodeScalars.lastIndex(where: { !$0.properties.isWhitespace }) else { return "" }
    return String(text.unicodeScalars[...last])
  }

  /// zmx ends a styled screen with the cursor's place, and Claude Code 2.1.353 puts it where the next letter goes.
  private static func cursor(in screen: String) -> (row: Int, column: Int)? {
    guard let place = screen.matches(of: /\x1B\[(\d+);(\d+)H/).last, let row = Int(place.1), let column = Int(place.2)
    else { return nil }
    return (row, column)
  }

  private static func isSuggestion(_ row: Substring) -> Bool {
    row.firstMatch(of: /^(?:\x1B\[[0-9;]*m)*[❯!]\xA0(?:\x1B\[[0-9;]*m)*\x1B\[2m/) != nil
  }

  /// Every kind of escape sequence: zmx ends a styled screen with ESC(B, which is neither a style nor a place.
  private static var style: Regex<Substring> {
    /\x1B\[[0-?]*[ -\/]*[@-~]|\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)|\x1B[ -\/]*[0-Z\\^-~]/
  }
}

nonisolated extension ClaudePrompt {
  /// What stands in it, without white space, which Claude and the width of the screen change.
  var letters: [Unicode.Scalar] {
    isSuggestion ? [] : rows.joined().unicodeScalars.filter { !$0.properties.isWhitespace }
  }

  /// Whether white space stands in the prompt: rows below the first, spaces in a row or before the cursor. Leaving
  /// shell mode takes it away with the !.
  var showsWhiteSpace: Bool {
    guard !isSuggestion, mode != .shell else { return false }
    return rows.count > 1 || cursorIsAfterWhiteSpace
      || rows.contains { $0.unicodeScalars.contains(where: \.properties.isWhitespace) }
  }

  /// Whether the prompt holds these words and nothing else, as far as it is in sight.
  func holds(_ typed: TypedWords, toTheEnd: Bool) -> Bool {
    var shown = TypedWords()
    shown.append(rows.joined(separator: "\n"))
    if isWhole { return mode == .words && shown.letters == typed.letters }
    guard toTheEnd ? mode == .words : mode != .shell else { return false }
    if shown.letters.isEmpty { return typed.lineEnds >= rows.count - 1 }
    return typed.letters.suffix(shown.letters.count) == shown.letters[...]
  }
}

/// Words as they can be compared with a screen: without white space, accents and letters that can't be seen. zmx writes
/// out only the first of several wide letters of one emoji, so a run of emoji counts as one.
nonisolated struct TypedWords: Equatable, Sendable {
  private static let emoji: Unicode.Scalar = "\u{1F600}"
  private(set) var letters: [Unicode.Scalar] = []
  private(set) var lineEnds = 0

  mutating func append(_ text: some StringProtocol) {
    for scalar in String(text).decomposedStringWithCanonicalMapping.unicodeScalars {
      if scalar.properties.isWhitespace {
        if scalar == "\n" { lineEnds += 1 }
        continue
      }
      lineEnds = 0
      guard !Self.isIgnored(scalar) else { continue }
      guard Self.isEmoji(scalar) else {
        letters.append(scalar)
        continue
      }
      if letters.last != Self.emoji { letters.append(Self.emoji) }
    }
  }

  private static func isIgnored(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .control, .format, .nonspacingMark, .enclosingMark: true
    default: ["\u{3164}", "\u{115F}", "\u{1160}"].contains(scalar)
    }
  }

  private static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x1F000...0x1FAFF, 0x203C, 0x2049, 0x2194, 0x27A1: true
    default: scalar.properties.generalCategory == .otherSymbol
    }
  }
}
