import Foundation

/// A plan as its card draws it: every line in order, blank ones too, with its Markdown marks. What a line is changes
/// its font and nothing else.
struct DrawnPlan: Equatable {
  enum Kind: Equatable {
    case words
    case heading
    /// A line of a code block or a table.
    case fixedWidth
  }

  struct Line: Equatable {
    var kind: Kind
    var drawn: DrawnWords

    /// Nothing to be read aloud.
    var isBlank: Bool { drawn.words.allSatisfy { $0 == " " } }
  }

  let lines: [Line]

  init(_ plan: ClaudePlan) {
    let texts = ClaudeCommand.lines(plan.text)
    lines = zip(Self.kinds(of: texts), texts).map { Line(kind: $0, drawn: DrawnWords($1)) }
  }

  private static func kinds(of lines: [String]) -> [Kind] {
    var (fence, isInATable) = (Fence?.none, false)
    return lines.indices.map { index in
      let line = PlanLine(lines[index])
      if let open = fence {
        if line.fence?.closes(open) == true { fence = nil }
        return .fixedWidth
      }
      if let opened = line.fence {
        (fence, isInATable) = (opened, false)
        return .fixedWidth
      }
      if line.isHeading {
        isInATable = false
        return .heading
      }
      let begins = line.hasABar && index + 1 < lines.count && PlanLine(lines[index + 1]).isBelowATablesHead
      isInATable = begins || (isInATable && !line.isBlank)
      return isInATable ? .fixedWidth : .words
    }
  }
}

/// The line that begins or ends a code block.
private struct Fence {
  var mark: Character
  var length: Int
  var hasWordsBehindIt: Bool

  func closes(_ open: Fence) -> Bool { mark == open.mark && length >= open.length && !hasWordsBehindIt }
}

private struct PlanLine {
  private static let blanks: Set<Unicode.Scalar> = [" ", "\t", "\r"]

  private let bare: Substring
  private let indent: Int

  init(_ line: String) {
    let scalars = line.unicodeScalars.drop { Self.blanks.contains($0) }
    indent = line.unicodeScalars.count - scalars.count
    let end = scalars.lastIndex { !Self.blanks.contains($0) }.map(scalars.index(after:)) ?? scalars.startIndex
    bare = Substring(scalars[..<end])
  }

  var isBlank: Bool { bare.isEmpty }

  var hasABar: Bool { bare.contains("|") }

  var isHeading: Bool {
    let level = bare.prefix { $0 == "#" }.count
    let rest = bare.dropFirst(level)
    return indent <= 3 && (1...6).contains(level) && (rest.isEmpty || rest.first == " " || rest.first == "\t")
  }

  var fence: Fence? {
    guard let mark = bare.first, mark == "`" || mark == "~" else { return nil }
    let length = bare.prefix { $0 == mark }.count
    let rest = bare.dropFirst(length)
    guard length >= 3, mark == "~" || !rest.contains("`") else { return nil }
    return Fence(mark: mark, length: length, hasWordsBehindIt: !rest.isEmpty)
  }

  /// Dashes under every column, as in `|---|:-:|`.
  var isBelowATablesHead: Bool {
    guard hasABar else { return false }
    var cells = bare.split(separator: "|", omittingEmptySubsequences: false).map { cell in
      cell.filter { $0 != " " && $0 != "\t" }
    }
    if cells.first?.isEmpty == true { cells.removeFirst() }
    if cells.last?.isEmpty == true { cells.removeLast() }
    return !cells.isEmpty && cells.allSatisfy { $0.wholeMatch(of: /:?-+:?/) != nil }
  }
}
