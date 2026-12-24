import ComposableArchitecture
import SwiftUI

struct ChatLineView: View {
  let line: ChatLine
  let store: StoreOf<ChatFeature>
  let sent: SentMessageActions
  let onTap: (ChatStep) -> Void

  var body: some View {
    switch line.kind {
    case .message(let text, let images):
      ChatMessage(text: text, images: images, isCut: line.isCut)
        .padding(.vertical, 10)
    case .reply(let text):
      VStack(alignment: .leading, spacing: 6) {
        ChatMarkdown(text: text)
        if line.isCut { ChatCutNotice() }
      }
      .padding(.vertical, 8)
    case .step(let step):
      ChatStepView(
        step: step, isOpen: store.openSteps.contains(step.toolUseID), details: store.details[step.toolUseID]?.shown
      ) { onTap(step) }
    case .compacted:
      ChatNote(text: "Conversation compacted", symbol: "arrow.down.right.and.arrow.up.left")
    case .problem(let text):
      ChatNote(text: text, symbol: "exclamationmark.triangle.fill", symbolStyle: .orange)
    case .notShown:
      ChatNote(text: "This part can't be shown here.", symbol: "eye.slash")
    case .sent(let message, let mayGoAgain):
      SentMessageView(message: message, mayGoAgain: mayGoAgain, actions: actions)
        .padding(.vertical, 10)
    }
  }

  private var actions: SentMessageActions {
    var actions = sent
    actions.offersTerminal = line.offersTerminal
    return actions
  }
}

struct ChatCutNotice: View {
  var body: some View {
    Text("Shortened. The terminal has all of it.")
      .font(.footnote)
      .foregroundStyle(.secondary)
  }
}

struct ChatMessage: View {
  let text: String
  let images: Int
  let isCut: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if !text.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(ChatPieces.text(text).enumerated()), id: \.offset) { Text(verbatim: $1) }
        }
        .textSelection(.enabled)
      }
      if images > 0 {
        Label(images == 1 ? "1 image" : "\(images) images", systemImage: "photo")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      if isCut { ChatCutNotice() }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.leading, 40)
  }
}

private struct ChatNote: View {
  let text: String
  let symbol: String
  var symbolStyle = Color.secondary

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      ChatSymbol(name: symbol).foregroundStyle(symbolStyle)
      Text(verbatim: text).foregroundStyle(.secondary)
    }
    .font(.subheadline)
    .padding(.vertical, 8)
  }
}
