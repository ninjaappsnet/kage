import SwiftUI

/// A shell command Claude asks permission for, with everything Kage's hook was handed about it. Nothing is cut or
/// scrolled by itself, so whoever sees the last line has had every line before it on the screen.
struct ClaudeCommandView: View {
  let command: ClaudeCommand

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(ChatAllowWords.title)
        .font(.headline)
      lines
      VStack(alignment: .leading, spacing: 12) {
        ForEach(ChatAllowWords.facts(of: command), id: \.name) { fact in
          NamedWords(
            name: fact.name,
            words: fact.isPath ? VisibleText(DrawnWords(path: fact.value), .folder) : VisibleText(fact.value, .words))
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private var lines: some View {
    let lines = ClaudeCommand.lines(command.text)
    return VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if lines.count > 1 {
            Text(String(index + 1))
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
              .frame(minWidth: 20, alignment: .trailing)
          }
          VisibleText(line, .command)
        }
        .accessibilityElement(children: .combine)
      }
    }
  }
}

struct NamedWords: View {
  let name: String
  let words: VisibleText

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(name)
        .font(.caption)
        .foregroundStyle(.secondary)
      words
    }
    .accessibilityElement(children: .combine)
  }
}

/// Below the last line: words for a refusal, then both decisions with the same weight.
struct ClaudeDecisionButtons: View {
  let card: ChatAnswerState.Card
  let mayDeny: Bool
  let mayAllow: Bool
  let send: @MainActor (ChatAnswerAction) -> Void
  let onTypedLine: () -> Void

  @Environment(\.dynamicTypeSize) private var size
  @FocusState private var isTyping: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(ChatAllowWords.wordsForClaude)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        TextField("", text: words, axis: .vertical)
          .textFieldStyle(.roundedBorder)
          .accessibilityLabel(ChatAllowWords.wordsForClaude)
          .focused($isTyping)
          .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in
            if isTyping { onTypedLine() }
          }
          .overlay(alignment: .bottom) { Color.clear.frame(height: 44).id(TypedLine(question: 0)) }
      }
      if card.hasRefusalWords {
        Text(ChatAllowWords.wordsStand(for: card.request))
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      layout {
        Button(ChatAllowWords.button(card.refusal)) { send(.denyTapped) }
          .buttonStyle(.bordered)
          .disabled(!mayDeny)
          .help(ChatAllowWords.help(card.refusal, about: card.request))
        Button(ChatAllowWords.button(.allow)) { send(.allowTapped) }
          .buttonStyle(.bordered)
          .disabled(!mayAllow)
          .help(ChatAllowWords.help(.allow, about: card.request))
          .background { ChatAnswerSight(part: .lastButton, id: card.request.id, send: send) }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
  }

  private var words: Binding<String> { Binding(get: { card.refusalWords }, set: { send(.refusalWordsChanged($0)) }) }
}
