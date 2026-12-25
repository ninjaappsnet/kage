import SwiftUI

/// A file change Claude asks permission for, with every line that goes or comes. Nothing is cut, folded or scrolled by
/// itself.
struct ClaudeChangeView: View {
  let change: ClaudeChange

  var body: some View {
    let drawn = DrawnChange(change)
    let digits = drawn.parts.reduce(1) { digits, part in
      if case .line(let line) = part { max(digits, String(line.number).count) } else { digits }
    }
    VStack(alignment: .leading, spacing: 16) {
      Text(drawn.title)
        .font(.headline)
      NamedWords(name: ChatChangeWords.file, words: VisibleText(drawn.path, .folder))
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Array(drawn.sentences.enumerated()), id: \.offset) { _, sentence in
          Text(sentence)
            .font(.subheadline)
            .isARowOfTheCard()
        }
      }
      if !drawn.parts.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(drawn.parts.enumerated()), id: \.offset) { _, part in
            switch part {
            case .line(let line): ChangedLine(line: line, digits: digits)
            case .sentence(let sentence):
              Text(sentence)
                .font(.caption)
                .foregroundStyle(.secondary)
                .isARowOfTheCard()
                .padding(.vertical, 6)
            }
          }
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct ChangedLine: View {
  let line: DrawnChange.Line
  let digits: Int

  @Environment(\.dynamicTypeSize) private var size
  @ScaledMetric(relativeTo: .caption) private var digit = 8

  var body: some View {
    layout {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(line.sign ?? " ")
          .font(CardFont.line.font.bold())
        Text(String(line.number))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(minWidth: digit * CGFloat(digits), alignment: .trailing)
      }
      .isARowOfTheCard()
      VisibleText(line.drawn, .line)
    }
    .padding(.vertical, 2)
    .padding(.horizontal, 2)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(tint)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(line.read)
  }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
  }

  private var tint: Color {
    switch line.sign {
    case "−": .red.opacity(0.12)
    case "+": .green.opacity(0.12)
    default: .clear
    }
  }
}
