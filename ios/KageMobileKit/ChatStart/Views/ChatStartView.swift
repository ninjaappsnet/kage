import ComposableArchitecture
import SwiftUI

/// Where the first message of a new conversation in a folder is written.
struct ChatStartView: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  let place: MacWorktree
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      if let content = ChatStartContent(store.state, place) {
        ChatStartPage(
          content: content, text: text,
          onPick: { store.send(.chatStart(.accountPicked(place, $0))) },
          onSend: { store.send(.chatStart(.sendTapped(place))) }
        )
        .navigationTitle("New Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") { dismiss() }
              .help("Go back. What you wrote stays here.")
          }
        }
      }
    }
    .presentationSizing(.page)
    .presentationBackground(.background)
    .alert($store.scope(state: \.alertOverNews, action: \.alert))
  }

  private var text: Binding<String> {
    Binding(
      get: { store.chatStart.starts[place]?.text ?? "" },
      set: { store.send(.chatStart(.textChanged(place, $0))) })
  }
}

private struct ChatStartPage: View {
  let content: ChatStartContent
  @Binding var text: String
  let onPick: (String) -> Void
  let onSend: () -> Void
  @State private var keyboard = TypingKeyboard()

  var body: some View {
    ContentUnavailableView {
      Label(content.folder, systemImage: "sparkles")
    } description: {
      Text("Claude starts here on \(content.mac) with your first message.")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    .task { keyboard.composeBar?.becomeFirstResponder() }
  }

  private var bar: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let notice = content.notice { ChatSendNotice(notice: notice, onOpenTerminal: nil) }
      if !content.accounts.isEmpty { accounts }
      HStack(alignment: .bottom, spacing: 8) {
        ComposeBox(
          text: $text, prompt: "Message Claude", keyboard: keyboard, startsSentencesLarge: true,
          send: content.maySend ? onSend : nil
        )
        .disabled(content.isOpening)
        if content.isOpening {
          ProgressView()
            .padding(8)
            .accessibilityLabel("Opening a tab on \(content.mac)")
        } else {
          Button("Send", systemImage: "arrow.up", action: onSend)
            .labelStyle(.iconOnly)
            .fontWeight(.semibold)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .disabled(!content.maySend)
            .help("Start Claude in \(content.folder) with this message (⌘Return)")
        }
      }
    }
    .chatWidth()
    .padding(.vertical, 8)
    .background(.bar, ignoresSafeAreaEdges: .bottom)
    .overlay(alignment: .top) { Divider() }
    .onChange(of: content.notice) { _, notice in
      if let notice { AccessibilityNotification.Announcement(notice.text).post() }
    }
  }

  private var accounts: some View {
    Picker(
      "Claude Account", selection: Binding(get: { content.account ?? "" }, set: onPick)
    ) {
      ForEach(content.accounts) { Text($0.name).tag($0.id) }
    }
    .pickerStyle(.menu)
    .disabled(!content.mayPickAccount)
    .help("The Claude account this conversation runs as")
  }
}
