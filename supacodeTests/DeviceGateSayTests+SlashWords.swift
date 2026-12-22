import Foundation
import Testing

@testable import supacode

extension DeviceGateSayTests {
  nonisolated private static let longWords = [
    "/" + String(repeating: "deep/", count: 300), "/" + String(repeating: "漢字/", count: 300),
  ]
  nonisolated private static let picture = "/tmp/a.png"

  /// Claude Code completes a word that begins with / while the cursor stands behind it, and then the prompt doesn't
  /// hold what was typed. No command is as long as a piece.
  nonisolated private struct TypedPieces {
    private(set) var typed = ""
    private var count = 0
    private var hasAWholePieceOfItsLastWord = false

    mutating func append(_ piece: String, before next: Character?) -> String? {
      typed += piece
      count += 1
      let limit = count == 1 ? 44 : 888
      let units = piece.utf16.count
      if piece.isEmpty { return "empty" }
      if piece.utf8.count > limit || units > 700 { return "too long: \(piece.utf8.count) bytes, \(units) units" }
      if piece.utf8.count(where: { $0 == 0x0A }) > 2 { return "three line ends" }
      if piece.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == picture }) {
        return "a whole path of an image"
      }
      let isFull = next.map { piece.utf8.count + $0.utf8.count > limit || units + $0.utf16.count > 700 } ?? false
      hasAWholePieceOfItsLastWord =
        !piece.contains(where: \.isWhitespace) && (hasAWholePieceOfItsLastWord || isFull)
      let start = typed.lastIndex(where: \.isWhitespace).map(typed.index(after:)) ?? typed.startIndex
      let isCompleted = typed[start...].first == "/" && typed.index(after: start) < typed.endIndex
      return isCompleted && !hasAWholePieceOfItsLastWord ? "ends in \(typed.suffix(30).debugDescription)" : nil
    }
  }

  private func expectPiecesThatClaudeTakesAsTyped(_ text: String) {
    var typed = TypedPieces()
    let pieces = DeviceSayText(text).pieces
    for (index, piece) in pieces.enumerated() {
      let next = index + 1 < pieces.count ? pieces[index + 1].first : nil
      guard let fault = typed.append(piece, before: next) else { continue }
      Issue.record("piece \(index + 1) of \(text.prefix(60).debugDescription), \(text.count) letters: \(fault)")
      return
    }
    #expect(typed.typed == " " + DeviceSayText(text).words + " ")
  }

  @Test(arguments: ["/Us", "/re", "/private/tmp/notes.txt", picture, "/wört/漢字"] + longWords, [" ", "\n"])
  func noPieceEndsInAWordThatBeginsWithASlashWhereverItStands(_ word: String, _ before: String) {
    for place in 0...760 {
      let words = String(repeating: "word ", count: place / 5 + 1).prefix(place) + "x"
      for after in [" and more", "\nnext"] { expectPiecesThatClaudeTakesAsTyped(words + before + word + after) }
    }
  }

  @Test(arguments: ["/Us", "/re", "/private/tmp/notes.txt", picture] + longWords)
  func noPieceEndsInAWordThatBeginsWithASlashOnAnyLine(_ word: String) {
    for own in [word, "see " + word, word + " and more"] {
      for line in 0...12 {
        let lines = (0...14).map { $0 == line ? own : "line \($0)" }
        expectPiecesThatClaudeTakesAsTyped(lines.joined(separator: "\n"))
      }
      expectPiecesThatClaudeTakesAsTyped("x" + String(repeating: "\n" + own, count: 9))
    }
  }

  @Test(arguments: anyTexts)
  func noPieceOfAnyTextEndsInAWordThatBeginsWithASlash(_ text: String) { expectPiecesThatClaudeTakesAsTyped(text) }
}
