import ComposableArchitecture
import SwiftUI

/// The messages, and the way back to the newest one while the reader is further up.
struct ChatLines: View {
  let store: StoreOf<ChatFeature>
  let lines: [ChatLine]
  let hasOlder: Bool
  /// The edges of the screen without anything of the chat's between them and the messages.
  let reachesUnder: Edge.Set
  var isJumpAway = false
  /// Asked by each message itself, because UIKit hosts them apart from the views around the list.
  var isResting: @MainActor () -> Bool = { false }
  let sent: SentMessageActions
  let onOpenFile: (ChatLine.ID, ChatFile) -> Void
  let onOpenTerminal: () -> Void

  @State private var isAtEnd = true
  @State private var jumps = 0
  @State private var filesShown = ChatFilesShown()

  var body: some View {
    ChatList(
      lines: lines, hasOlder: hasOlder, jumps: jumps, isAtEnd: $isAtEnd,
      onNearStart: { store.send(.olderWanted) },
      row: { line, hold in
        RestingLine(isResting: isResting) {
          ChatLineView(line: line, store: store, sent: sent) { step in
            hold()
            store.send(.stepTapped(step.toolUseID))
          }
          if line.saysPlanAnswer { ChatPlanAnswer(onOpenTerminal: onOpenTerminal) }
          if !line.files.isEmpty {
            ChatLineFiles(line: line.id, files: line.files, shown: filesShown, onHold: hold) {
              onOpenFile(line.id, $0)
            }
          }
        }
        .chatWidth()
        .environment(\.openURL, OpenURLAction { ChatLinks.opens($0) ? .systemAction : .discarded })
      }
    )
    .ignoresSafeArea(edges: reachesUnder)
    .onChange(of: lastSent) { _, message in
      if message != nil { jumps += 1 }
    }
    .overlay(alignment: .bottomTrailing) {
      if !isAtEnd { jumpButton.restsWithTheBox().away(isJumpAway) }
    }
  }

  private var lastSent: SentMessage.ID? {
    if case .sent(let message, _) = lines.last?.kind { message.id } else { nil }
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

private struct RestingLine<Content: View>: View {
  let isResting: @MainActor () -> Bool
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) { content }
      .disabled(isResting())
  }
}
