import SwiftUI
import UIKit

/// The fonts Claude's words stand in on a card.
struct CardFont: Equatable, Sendable {
  let font: Font
  /// SwiftUI breaks a long word with a hyphen that Claude's own text doesn't have.
  var takesHyphens = false

  static let command = Self(font: .callout.monospaced())
  static let line = Self(font: .footnote.monospaced())
  static let folder = Self(font: .subheadline.monospaced())
  static let words = Self(font: .subheadline, takesHyphens: true)
  static let question = Self(font: .headline, takesHyphens: true)
  static let heading = Self(font: .caption.weight(.semibold), takesHyphens: true)
  static let option = Self(font: .body, takesHyphens: true)
  static let code = Self(font: .caption.monospaced())
  static let plan = Self(font: .callout)
  static let planHeading = Self(font: .callout.bold())
}

/// Claude's words as the card draws them, in rows one below the other. VoiceOver reads the same value.
struct DrawnWords: Equatable {
  struct Row: Equatable {
    var pieces: [ChatAnswerWords.Piece]
    var endsItsLine: Bool

    var words: String { pieces.map(\.text).joined() }
  }

  let rows: [Row]

  init(_ text: String) {
    rows = ClaudeCommand.lines(text).flatMap { line in
      let pieces = ChatAllowWords.pieces(of: line)
      return pieces.enumerated().map { index, piece in
        Row(pieces: ChatAnswerWords.visible(piece), endsItsLine: index == pieces.count - 1)
      }
    }
  }

  /// A path is one line, so a line end in it is drawn as its code too, as the `lookalikes` are.
  init(path: String, lookalikes: Set<Unicode.Scalar> = []) {
    self.init(line: Array(DrawnScalars(path[...], lookalikes: lookalikes.union(["\n"]))))
  }

  init(line: [DrawnScalars.Drawn]) {
    var (rows, rest) = ([Row](), line[...])
    while let length = ChatAllowWords.lengthOfAPiece(rest) {
      rows.append(Row(pieces: ChatAnswerWords.pieces(rest.prefix(length)), endsItsLine: false))
      rest = rest.dropFirst(length)
    }
    self.rows = rows + [Row(pieces: ChatAnswerWords.pieces(rest), endsItsLine: true)]
  }

  var words: String {
    rows.indices.map { rows[$0].words + (rows[$0].endsItsLine && $0 < rows.count - 1 ? "\n" : "") }.joined()
  }
}

/// Text from Claude with every hidden and direction character drawn as its code, and nothing of it outside its own
/// rows. VoiceOver reads what it draws.
struct VisibleText: View {
  private let drawn: DrawnWords
  private let font: CardFont

  init(_ text: String, _ font: CardFont) { self.init(DrawnWords(text), font) }

  init(_ drawn: DrawnWords, _ font: CardFont) { (self.drawn, self.font) = (drawn, font) }

  var body: some View {
    if drawn.rows.count == 1 {
      RowOfWords(row: drawn.rows[0], font: font)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(drawn.rows.enumerated()), id: \.offset) { _, row in RowOfWords(row: row, font: font) }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(drawn.words)
    }
  }
}

/// Its text keeps the height it needs: a stack offers texts of equal flexibility equal shares, and one with a higher
/// first row than the others would draw "…" in place of its last row.
private struct RowOfWords: View {
  let row: DrawnWords.Row
  let font: CardFont

  @Environment(\.fontResolutionContext) private var fonts

  /// The code for text in no language: in any other SwiftUI breaks a long word with a hyphen the command doesn't have.
  private static let withoutHyphens = Locale.Language(languageCode: "zxx")

  var body: some View {
    let room = InkRoom(row, font, fonts)
    Text(words)
      .font(font.font)
      .typesettingLanguage(Self.withoutHyphens, isEnabled: !font.takesHyphens)
      .lineSpacing(room.above + room.below)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, room.above)
      .padding(.bottom, room.below)
      .isARowOfTheCard()
  }

  private var words: AttributedString {
    guard !row.pieces.isEmpty else { return " " }
    return row.pieces.reduce(into: AttributedString()) { drawn, piece in
      var part = AttributedString(piece.text)
      if piece.isHidden {
        part.foregroundColor = .secondary
        part.font = CardFont.code.font
      }
      if piece.isBlank { part.foregroundColor = .secondary }
      drawn += part
    }
  }
}

/// SwiftUI gives a row the height of its own font, also where marks or letters of another font reach further.
private struct InkRoom {
  private(set) var above: CGFloat = 0
  private(set) var below: CGFloat = 0

  /// What the measured outlines and the drawn pixels differ by at most.
  private static let margin: CGFloat = 1

  init(_ row: DrawnWords.Row, _ font: CardFont, _ fonts: Font.Context) {
    guard row.pieces.contains(where: { !$0.isHidden && !$0.text.utf8.allSatisfy { $0 < 0x80 } }) else { return }
    let (own, code) = (font.font.resolve(in: fonts).ctFont, CardFont.code.font.resolve(in: fonts).ctFont)
    let words = NSMutableAttributedString()
    for piece in row.pieces {
      words.append(NSAttributedString(string: piece.text, attributes: [.font: piece.isHidden ? code : own]))
    }
    let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(words), .useGlyphPathBounds)
    guard !ink.isNull else { return }
    above = max(0, (ink.maxY - CTFontGetAscent(own) + Self.margin).rounded(.up))
    below = max(0, (-CTFontGetDescent(own) - ink.minY + Self.margin).rounded(.up))
  }
}
