import SwiftUI

/// What can be done about a message that may have arrived or stands in Claude's prompt.
@MainActor
struct SentMessageActions {
  var sendAgain: (SentMessage.ID) -> Void
  var remove: (SentMessage.ID) -> Void
  var openTerminal: () -> Void
}

/// A message the conversation doesn't show yet, in the place its row will have.
struct SentMessageView: View {
  let message: SentMessage
  let mayGoAgain: Bool
  let actions: SentMessageActions

  var body: some View {
    VStack(alignment: .trailing, spacing: 6) {
      ChatMessage(text: DeviceSayText(message.text).words, images: 0, isCut: false)
      if let doubt = message.doubt {
        Label {
          Text(doubt)
        } icon: {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 40)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) { buttons }
          VStack(alignment: .trailing, spacing: 8) { buttons }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      } else {
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini).accessibilityHidden(true)
          Text("Sending…")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }

  @ViewBuilder private var buttons: some View {
    Button("Remove") { actions.remove(message.id) }
      .help("Take this message off the chat on this device")
    Button("Send Again") { actions.sendAgain(message.id) }
      .disabled(!mayGoAgain)
      .help("Send this message to Claude once more")
    OpenTerminalButton(action: actions.openTerminal)
  }
}
