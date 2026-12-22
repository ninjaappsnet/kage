import SwiftUI

/// Under a chat: the box its messages are written in, and why the last one came back to it.
struct ChatSendBar: View {
  let notice: ChatSendState.Notice?
  @Binding var draft: String
  let canSend: Bool
  let onSend: () -> Void
  let onOpenTerminal: () -> Void
  var onCoverChanged: (Bool) -> Void = { _ in }
  /// Of the file that is open over the chat.
  var path: String?

  @State private var keyboard = TypingKeyboard()
  @State private var passes: MainLoopPasses?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let notice { ChatSendNotice(notice: notice, onOpenTerminal: onOpenTerminal) }
      HStack(alignment: .bottom, spacing: 8) {
        if let path { InsertPathButton(path: path, keyboard: keyboard) }
        ComposeBox(
          text: $draft, prompt: "Message Claude", keyboard: keyboard, startsSentencesLarge: true,
          send: mayGo ? { sendUnlessCovered() } : nil)
        Button("Send", systemImage: "arrow.up", action: onSend)
          .labelStyle(.iconOnly)
          .fontWeight(.semibold)
          .buttonStyle(.borderedProminent)
          .buttonBorderShape(.circle)
          .disabled(!mayGo)
          .help("Send the message to Claude (⌘Return)")
      }
    }
    .chatWidth()
    .padding(.vertical, 8)
    .background(.bar, ignoresSafeAreaEdges: .bottom)
    .overlay(alignment: .top) { Divider() }
    .onAppear {
      keyboard.coverChanged = onCoverChanged
      passes = MainLoopPasses { [keyboard] in keyboard.look() }
    }
    .onDisappear { passes = nil }
    .onChange(of: notice) { _, notice in
      if let notice { AccessibilityNotification.Announcement(notice.text).post() }
    }
  }

  private func sendUnlessCovered() {
    keyboard.look()
    if keyboard.isCovered != true { onSend() }
  }

  private var mayGo: Bool { canSend && !draft.allSatisfy(\.isWhitespace) }
}

struct ChatSendNotice: View {
  let notice: ChatSendState.Notice
  /// Nil where there is no terminal to open.
  let onOpenTerminal: (() -> Void)?

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        text.lineLimit(1)
        Spacer(minLength: 0)
        button
      }
      VStack(alignment: .leading, spacing: 8) {
        text.fixedSize(horizontal: false, vertical: true)
        button
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var text: some View {
    Label {
      Text(notice.text)
    } icon: {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
    }
    .font(.subheadline)
  }

  @ViewBuilder private var button: some View {
    if notice.offersTerminal, let onOpenTerminal {
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
  }
}
