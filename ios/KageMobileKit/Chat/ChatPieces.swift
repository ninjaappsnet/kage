/// Long text in parts short enough to be drawn: a view taller or wider than a layer can be stays blank.
enum ChatPieces {
  private static let newline: Character = "\n"

  static func text(_ text: String, longest: Int = 2_000) -> [String] {
    var pieces: [String] = []
    var piece = ""
    for line in text.split(separator: newline, omittingEmptySubsequences: false).flatMap({ cut($0, longest) }) {
      if !pieces.isEmpty || !piece.isEmpty, piece.count + 1 + line.count > longest {
        pieces.append(piece)
        piece = String(line)
      } else {
        piece += piece.isEmpty && pieces.isEmpty ? line : "\n" + line
      }
    }
    return pieces + [piece]
  }

  static func code(_ code: String, longestLine: Int, linesPerPiece: Int = 60) -> [String] {
    let lines = code.split(separator: newline, omittingEmptySubsequences: false).flatMap { cut($0, longestLine) }
    return runs(lines, linesPerPiece).map { $0.joined(separator: "\n") }
  }

  static func diff(_ lines: [DeviceChatDetails.Line], longestLine: Int, linesPerPiece: Int = 60) -> [DiffPiece] {
    var pieces: [DiffPiece] = []
    for line in lines {
      let piece = DiffPiece(line, longestLine: longestLine)
      if pieces.last?.kind == piece.kind {
        pieces[pieces.count - 1].lines += piece.lines
      } else {
        pieces.append(piece)
      }
    }
    return pieces.flatMap { piece in
      runs(piece.lines, linesPerPiece).map { DiffPiece(kind: piece.kind, lines: Array($0)) }
    }
  }

  fileprivate static func cut(_ line: some StringProtocol, _ longest: Int) -> [String] {
    var rest = line[...]
    var parts: [String] = []
    repeat {
      parts.append(String(rest.prefix(longest)))
      rest = rest.dropFirst(longest)
    } while !rest.isEmpty
    return parts
  }

  private static func runs<Line>(_ lines: [Line], _ length: Int) -> [ArraySlice<Line>] {
    stride(from: 0, to: lines.count, by: length).map { lines[$0..<min($0 + length, lines.count)] }
  }
}

/// Lines of a diff that follow each other and are of one kind.
struct DiffPiece: Equatable {
  enum Kind { case same, removed, added }

  var kind: Kind
  var lines: [String]
}

extension DiffPiece {
  fileprivate init(_ line: DeviceChatDetails.Line, longestLine: Int) {
    let text: String
    switch line {
    case .same(let line): (kind, text) = (.same, line)
    case .removed(let line): (kind, text) = (.removed, line)
    case .added(let line): (kind, text) = (.added, line)
    }
    lines = ChatPieces.cut(text, longestLine)
  }
}
