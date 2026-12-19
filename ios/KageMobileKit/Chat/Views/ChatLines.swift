import ComposableArchitecture
import SwiftUI

/// The messages, and the way back to the newest one while the reader is further up.
struct ChatLines: View {
  let store: StoreOf<ChatFeature>
  let lines: [ChatLine]
  let hasOlder: Bool
  /// The edges of the screen without anything of the chat's between them and the messages.
  let reachesUnder: Edge.Set
  /// What each line names.
  var files: [ChatLine.ID: [ChatFile]] = [:]
  var onOpenFile: (ChatLine.ID, ChatFile) -> Void = { _, _ in }

  @State private var isAtEnd = true
  @State private var jumps = 0
  @State private var filesShown = ChatFilesShown()

  var body: some View {
    ChatList(
      lines: lines, hasOlder: hasOlder, jumps: jumps, isAtEnd: $isAtEnd,
      onNearStart: { store.send(.olderWanted) },
      row: { line, hold in
        VStack(alignment: .leading, spacing: 0) {
          ChatLineView(line: line, store: store) { step in
            hold()
            store.send(.stepTapped(step.toolUseID))
          }
          if let named = files[line.id], !named.isEmpty {
            ChatLineFiles(line: line.id, files: named, shown: filesShown, onHold: hold) { onOpenFile(line.id, $0) }
          }
        }
        .chatWidth()
        .environment(\.openURL, OpenURLAction { ChatLinks.opens($0) ? .systemAction : .discarded })
      }
    )
    .ignoresSafeArea(edges: reachesUnder)
    .overlay(alignment: .bottomTrailing) {
      if !isAtEnd { jumpButton }
    }
  }

  private var jumpButton: some View {
    Button {
      jumps += 1
    } label: {
      Image(systemName: "arrow.down")
        .font(.body.weight(.semibold))
        .frame(width: 28, height: 28)
    }
    .buttonStyle(.glass)
    .buttonBorderShape(.circle)
    .accessibilityLabel("Jump to Newest")
    .help("Jump to the newest message")
    .padding(16)
  }
}
