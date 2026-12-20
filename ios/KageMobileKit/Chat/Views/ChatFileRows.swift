import SwiftUI

/// The messages whose files are all shown, not only the first few.
@MainActor
@Observable
final class ChatFilesShown {
  var all: Set<ChatLine.ID> = []

  nonisolated deinit {}
}

/// The files a message names, below it.
struct ChatFileRows: View {
  static let fewest = 5

  let files: [ChatFile]
  let showsAll: Bool
  let onShowAll: () -> Void
  let onOpen: (ChatFile) -> Void

  var body: some View {
    let shown = showsAll ? files : Array(files.prefix(Self.fewest))
    VStack(alignment: .leading, spacing: 0) {
      ForEach(shown) { file in
        if file != shown.first { Divider() }
        Button {
          onOpen(file)
        } label: {
          ChatFileLabel(file: file)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(file.name), in \(file.folder)")
        .help("Open \(file.name)")
      }
      if shown.count < files.count {
        Divider()
        Button(action: onShowAll) {
          Text("Show all \(files.count)")
            .font(.subheadline)
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show every file this message names")
      }
    }
    .padding(.horizontal, 14)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
  }
}

private struct ChatFileLabel: View {
  let file: ChatFile

  var body: some View {
    HStack(spacing: 10) {
      ChatSymbol(name: file.symbol)
        .foregroundStyle(.tint)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: file.name)
          .font(.subheadline.weight(.medium))
          .lineLimit(2)
          .truncationMode(.middle)
        Text(verbatim: file.folder)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.head)
      }
      .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
      Image(systemName: "chevron.right")
        .imageScale(.small)
        .fontWeight(.semibold)
        .foregroundStyle(.tertiary)
        .accessibilityHidden(true)
    }
    .padding(.vertical, 9)
    .contentShape(.rect)
  }
}

struct ChatLineFiles: View {
  let line: ChatLine.ID
  let files: [ChatFile]
  let shown: ChatFilesShown
  /// Called before the rows grow.
  let onHold: () -> Void
  let onOpen: (ChatFile) -> Void

  var body: some View {
    ChatFileRows(
      files: files, showsAll: shown.all.contains(line),
      onShowAll: {
        onHold()
        shown.all.insert(line)
      },
      onOpen: onOpen
    )
    .padding(.top, 2)
    .padding(.bottom, 10)
  }
}
