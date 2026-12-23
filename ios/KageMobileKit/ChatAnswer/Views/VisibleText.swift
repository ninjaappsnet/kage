import SwiftUI
import UIKit

/// The fonts Claude's words stand in on a card.
struct CardFont: Equatable, Sendable {
  let font: Font
  let style: UIFont.TextStyle
  var isMonospaced = false
  var isSemibold = false

  static let command = Self(font: .callout.monospaced(), style: .callout, isMonospaced: true)
  static let line = Self(font: .footnote.monospaced(), style: .footnote, isMonospaced: true)
  static let folder = Self(font: .subheadline.monospaced(), style: .subheadline, isMonospaced: true)
  static let words = Self(font: .subheadline, style: .subheadline)
  static let question = Self(font: .headline, style: .headline)
  static let heading = Self(font: .caption.weight(.semibold), style: .caption1, isSemibold: true)
  static let option = Self(font: .body, style: .body)
  static let code = Self(font: .caption.monospaced(), style: .caption1, isMonospaced: true)

  func measuring(at size: DynamicTypeSize) -> UIFont {
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    let plain = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: traits)
    if isSemibold { return .systemFont(ofSize: plain.pointSize, weight: .semibold) }
    return UIFont(descriptor: isMonospaced ? plain.withDesign(.monospaced) ?? plain : plain, size: 0)
  }
}

/// Claude's words as the card draws them, in rows one below the other. VoiceOver reads the same value.
struct DrawnWords: Equatable {
  struct Row: Equatable {
    var pieces: [ChatAnswerWords.Piece]
    var endsItsLine: Bool

    var words: String { pieces.map(\.text).joined() }
  }

  let rows: [Row]

  /// Drawn as their codes besides what is hidden: the `lookalikes`.
  init(_ text: String, lookalikes: Set<Unicode.Scalar> = []) {
    rows = ClaudeCommand.lines(text).flatMap { line in
      let pieces = ChatAllowWords.pieces(of: line, lookalikes: lookalikes)
      return pieces.enumerated().map { index, piece in
        Row(pieces: ChatAnswerWords.visible(piece, lookalikes: lookalikes), endsItsLine: index == pieces.count - 1)
      }
    }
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

private struct RowOfWords: View {
  let row: DrawnWords.Row
  let font: CardFont

  @Environment(\.dynamicTypeSize) private var size

  /// The code for text in no language: in any other SwiftUI breaks a long word with a hyphen the command doesn't have.
  private static let withoutHyphens = Locale.Language(languageCode: "zxx")

  var body: some View {
    let room = InkRoom(row, font, size)
    Text(words)
      .font(font.font)
      .typesettingLanguage(Self.withoutHyphens, isEnabled: font.isMonospaced)
      .lineSpacing(room.above + room.below)
      .padding(.top, room.above)
      .padding(.bottom, room.below)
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

  init(_ row: DrawnWords.Row, _ font: CardFont, _ size: DynamicTypeSize) {
    guard row.pieces.contains(where: { !$0.isHidden && !$0.text.utf8.allSatisfy { $0 < 0x80 } }) else { return }
    let (own, code) = (font.measuring(at: size), CardFont.code.measuring(at: size))
    let words = NSMutableAttributedString()
    for piece in row.pieces {
      words.append(NSAttributedString(string: piece.text, attributes: [.font: piece.isHidden ? code : own]))
    }
    let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(words), .useGlyphPathBounds)
    guard !ink.isNull else { return }
    above = max(0, (ink.maxY - own.ascender + Self.margin).rounded(.up))
    below = max(0, (own.descender - ink.minY + Self.margin).rounded(.up))
  }
}
