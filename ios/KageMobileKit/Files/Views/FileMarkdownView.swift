import MarkdownUI
import SwiftUI

/// A Markdown file with its formatting. Nothing in it is loaded or opens anything.
struct FileMarkdownView: View {
  private enum Shown {
    case formatted([MarkdownChunk])
    case source
  }

  /// A table or paragraph is laid out whole, and one of this length takes about a second.
  private nonisolated static let longestPart = 30_000

  let text: FileText

  @State private var shown: Shown?

  var body: some View {
    Group {
      switch shown {
      case .formatted(let parts): FormattedMarkdown(parts: parts)
      case .source:
        FileTextView(text: text)
          .safeAreaInset(edge: .top, spacing: 0) {
            Text("Too long to be formatted.")
              .font(.callout)
              .foregroundStyle(.secondary)
              .padding(8)
              .frame(maxWidth: .infinity)
              .background(.bar)
          }
      case nil: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: text) { shown = await Self.parts(text.text).map(Shown.formatted) ?? .source }
  }

  /// Nil when a part is too long to be laid out.
  @concurrent
  private static func parts(_ text: String) async -> sending [MarkdownChunk]? {
    let parts = MarkdownContent(text).withoutLinks().chunked(maxCharacters: ChatMarkdown.longestPart)
    let isTooLong = parts.contains { $0.content.renderPlainText().utf8.count > longestPart }
    return isTooLong ? nil : parts
  }
}

private struct FormattedMarkdown: View {
  let parts: [MarkdownChunk]

  var body: some View {
    List {
      ForEach(Array(parts.enumerated()), id: \.offset) {
        Markdown($1.content).markdownChunkSpacing($1)
          .chatWidth()
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 0)
    .contentMargins(.vertical, 16, for: .scrollContent)
    .chatMarkdownStyle()
  }
}
