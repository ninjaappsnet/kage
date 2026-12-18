import SwiftUI

/// Code or output in a fixed-width font. It scrolls sideways, and a long one opens on a tap.
struct ChatCode: View {
  private static let linesAtFirst = 24

  let code: String

  @State private var isWhole = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
    let isShort = isWhole || lines.count <= Self.linesAtFirst + 6
    let shown = isShort ? code : lines.prefix(Self.linesAtFirst).joined(separator: "\n")
    ChatCodeBox(lineCount: lines.count, isWhole: isShort ? .constant(true) : $isWhole) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(ChatPieces.code(shown, longestLine: textSize.longestCodeLine).enumerated()), id: \.offset) {
          Text(verbatim: $1)
        }
      }
      .fixedSize()
      .padding(.horizontal, 12)
    }
  }
}

/// What a step changed in a file.
struct ChatDiff: View {
  private static let linesAtFirst = 40

  let lines: [DeviceChatDetails.Line]

  @State private var isWhole = false
  @State private var width: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let isShort = isWhole || lines.count <= Self.linesAtFirst + 10
    let shown = isShort ? lines : Array(lines.prefix(Self.linesAtFirst))
    ChatCodeBox(lineCount: lines.count, isWhole: isShort ? .constant(true) : $isWhole) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(ChatPieces.diff(shown, longestLine: textSize.longestCodeLine).enumerated()), id: \.offset) {
          DiffPieceView(piece: $1)
        }
      }
      .frame(minWidth: width, alignment: .leading)
      .fixedSize()
    }
    .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
  }
}

private struct DiffPieceView: View {
  let piece: DiffPiece

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Text(verbatim: Array(repeating: sign, count: piece.lines.count).joined(separator: "\n"))
        .foregroundStyle(tint)
        .accessibilityHidden(true)
      Text(verbatim: piece.lines.joined(separator: "\n"))
        .accessibilityLabel(Text(verbatim: spoken + piece.lines.joined(separator: "\n")))
    }
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(tint.opacity(piece.kind == .same ? 0 : 0.16))
  }

  private var sign: String {
    switch piece.kind {
    case .same: " "
    case .removed: "-"
    case .added: "+"
    }
  }

  private var spoken: String {
    switch piece.kind {
    case .same: ""
    case .removed: "Removed: "
    case .added: "Added: "
    }
  }

  private var tint: Color {
    switch piece.kind {
    case .same: .secondary
    case .removed: .red
    case .added: .green
    }
  }
}

private struct ChatCodeBox<Content: View>: View {
  let lineCount: Int
  @Binding var isWhole: Bool
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ScrollView(.horizontal) {
        content
          .font(.footnote.monospaced())
          .textSelection(.enabled)
          .padding(.vertical, 10)
      }
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      if !isWhole {
        Divider()
        Button("Show All \(lineCount) Lines") { isWhole = true }
          .help("Show the whole text")
          .font(.footnote)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
      }
    }
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 10))
    .clipShape(.rect(cornerRadius: 10))
  }
}

extension DynamicTypeSize {
  /// How many characters of a line of code fit into what can be drawn at this size.
  fileprivate var longestCodeLine: Int { isAccessibilitySize ? 120 : 400 }
}
