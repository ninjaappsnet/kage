import Foundation

nonisolated struct DeviceSayText: Equatable, Sendable {
  static let mostBytes = 15_000
  static let mostLines = 100
  static let mostTime: Duration = .seconds(10)

  let words: String

  /// An Esc among the words could end the paste they are typed as.
  init(_ text: String) {
    var kept = String.UnicodeScalarView()
    var isAfterReturn = false
    for scalar in text.unicodeScalars {
      if scalar == "\r" || scalar.properties.generalCategory == .lineSeparator
        || scalar.properties.generalCategory == .paragraphSeparator
      {
        kept.append("\n")
      } else if scalar == "\n" {
        if !isAfterReturn { kept.append(scalar) }
      } else if scalar == "\t" || scalar.properties.generalCategory != .control {
        kept.append(scalar)
      }
      isAfterReturn = scalar == "\r"
    }
    words = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var obstacle: DeviceSayObstacle? {
    let visible = Self.visible(words)
    if visible.allSatisfy(\.isWhitespace) { return .empty }
    if Self.isCommand(visible) { return .command }
    let lines = words.unicodeScalars.count { $0 == "\n" } + 1
    return words.utf8.count > Self.mostBytes || lines > Self.mostLines ? .tooLong : nil
  }

  private static func isCommand(_ visible: String) -> Bool {
    let first = visible.drop(while: \.isWhitespace).prefix { !$0.isWhitespace }
    return first.unicodeScalars.first == "/" && first.unicodeScalars.count { $0 == "/" } == 1
  }

  private static func visible(_ text: String) -> String {
    String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { scalar in
          if scalar.properties.isWhitespace { return true }
          if scalar.properties.isDefaultIgnorableCodePoint { return false }
          switch scalar.properties.generalCategory {
          case .control, .format, .privateUse, .unassigned, .surrogate: return false
          default: return true
          }
        }))
  }
}

nonisolated extension DeviceSayText {
  nonisolated private struct Limits {
    var bytes: Int
    var units: Int
  }

  /// With a key before it, as measured on Claude Code 2.1.353: from 64 bytes on it reads keys as text.
  private static let first = Limits(bytes: 44, units: 700)
  /// Claude marks a paste of more than 800 characters or of three line ends as pasted material. The terminal holds
  /// 1,022 bytes, and a longer write can look taken before it is.
  private static let others = Limits(bytes: 900 - pasteStart.count - pasteEnd.count, units: 700)
  private static let mostLineEnds = 2
  private static let pasteStart = Data("\u{1B}[200~".utf8)
  private static let pasteEnd = Data("\u{1B}[201~".utf8)

  static func pasted(_ piece: String) -> Data { pasteStart + Data(piece.utf8) + pasteEnd }

  /// The space in front keeps ! from starting a shell command. Without the one at the end a backslash turns the
  /// Return into a line end, and after @ and a path the Return only closes Claude's list of files.
  var pieces: [String] {
    var rest = Substring(" " + words + " ")
    var pieces = [String(Self.piece(of: &rest, within: Self.first))]
    while !rest.isEmpty { pieces.append(String(Self.piece(of: &rest, within: Self.others))) }
    return pieces
  }

  private static func piece(of rest: inout Substring, within limits: Limits) -> Substring {
    var (bytes, units, lineEnds) = (0, 0, 0)
    func fits(_ text: some StringProtocol) -> Bool {
      bytes += text.utf8.count
      units += text.utf16.count
      lineEnds += text.utf8.count { $0 == 0x0A }
      return bytes <= limits.bytes && units <= limits.units && lineEnds <= mostLineEnds
    }
    var end = rest.startIndex
    while end < rest.endIndex, fits(rest[end...end]) { end = rest.index(after: end) }
    if end == rest.startIndex {
      (bytes, units, lineEnds) = (0, 0, 0)
      let scalars = rest.unicodeScalars
      while end < rest.endIndex, fits(String(scalars[end])) { end = scalars.index(after: end) }
    }
    if let image = rest[..<end].firstMatch(of: pathOfAnImage) { end = rest.index(before: image.range.upperBound) }
    if let slash = startOfASlashWord(at: end, in: rest) { end = rest.index(after: slash) }
    defer { rest = rest[end...] }
    return rest[..<end]
  }

  /// Claude completes a word that begins with / while the cursor stands behind it, and then the prompt doesn't hold
  /// what was typed. Behind the / alone it completes nothing, and no command is as long as a piece.
  private static func startOfASlashWord(at end: Substring.Index, in rest: Substring) -> Substring.Index? {
    let start = rest[..<end].lastIndex(where: \.isWhitespace).map(rest.index(after:)) ?? rest.startIndex
    return start < end && rest[start] == "/" ? start : nil
  }

  /// Claude takes a pasted line of nothing but such paths out of the text and reads the images, so a piece ends
  /// before the last letter of one.
  private static var pathOfAnImage: Regex<Substring> {
    /(?:^|[\s"'])\/[^\n]*?\.(?:png|jpe?g|gif|webp)(?=["'\s]*(?:$|\n|\s\/))/.ignoresCase()
  }
}
