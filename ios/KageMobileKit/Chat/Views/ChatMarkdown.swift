import MarkdownUI
import SwiftUI

/// Claude's text with its formatting. Nothing in it is loaded from the network.
struct ChatMarkdown: View {
  nonisolated static let longestPart = 2_000

  let text: String

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(MarkdownContent(text).chunked(maxCharacters: Self.longestPart).enumerated()), id: \.offset) {
        Markdown($1.content).markdownChunkSpacing($1)
      }
    }
    .chatMarkdownStyle()
  }
}

extension View {
  /// Draws the Markdown in this view as the chat does, without loading its images.
  func chatMarkdownStyle() -> some View {
    markdownTheme(.chat)
      .markdownImageProvider(ImagesNotLoaded())
      .markdownInlineImageProvider(ImagesNotLoaded())
      .textSelection(.enabled)
  }
}

private struct ImagesNotLoaded: ImageProvider, InlineImageProvider {
  func makeImage(url: URL?) -> some View {
    Label("Image not loaded", systemImage: "photo")
      .font(.subheadline)
      .foregroundStyle(.secondary)
  }

  func image(with url: URL, label: String) -> Image { Image(systemName: "photo") }
}

extension Theme {
  @MainActor fileprivate static let chat = Theme()
    .code {
      FontFamilyVariant(.monospaced)
      FontSize(.em(0.88))
      BackgroundColor(Color(.secondarySystemBackground))
    }
    .strong { FontWeight(.semibold) }
    .link { ForegroundColor(.accentColor) }
    .heading1 { heading($0, size: 1.35) }
    .heading2 { heading($0, size: 1.2) }
    .heading3 { heading($0, size: 1.08) }
    .heading4 { heading($0, size: 1) }
    .heading5 { heading($0, size: 1) }
    .heading6 { heading($0, size: 1) }
    .paragraph { configuration in
      configuration.label
        .fixedSize(horizontal: false, vertical: true)
        .relativeLineSpacing(.em(0.15))
        .markdownMargin(top: .zero, bottom: .em(0.8))
    }
    .listItem { configuration in
      configuration.label.markdownMargin(top: .em(0.3))
    }
    .blockquote { configuration in
      configuration.label
        .markdownTextStyle { ForegroundColor(.secondary) }
        .padding(.leading, 14)
        .overlay(alignment: .leading) { Capsule().fill(Color(.separator)).frame(width: 3) }
    }
    .codeBlock { configuration in
      ChatCode(code: configuration.content.trimmingCharacters(in: .newlines))
        .markdownMargin(top: .zero, bottom: .em(0.8))
    }
    .table { configuration in
      configuration.label
        .fixedSize(horizontal: false, vertical: true)
        .markdownTableBorderStyle(.init(.horizontalBorders, color: Color(.separator)))
        .markdownMargin(top: .zero, bottom: .em(0.8))
    }
    .tableCell { configuration in
      configuration.label
        .markdownTextStyle {
          if configuration.row == 0 { FontWeight(.semibold) }
          FontSize(.em(0.94))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        .padding(.trailing, 14)
    }
    .thematicBreak { Divider().markdownMargin(top: .em(1), bottom: .em(1)) }

  @MainActor private static func heading(_ configuration: BlockConfiguration, size: CGFloat) -> some View {
    configuration.label
      .fixedSize(horizontal: false, vertical: true)
      .markdownMargin(top: .em(1), bottom: .em(0.5))
      .markdownTextStyle {
        FontWeight(.semibold)
        FontSize(.em(size))
      }
  }
}
