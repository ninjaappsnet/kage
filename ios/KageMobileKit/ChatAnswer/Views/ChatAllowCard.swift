import SwiftUI

/// A shell command Claude asks permission for, with everything Kage's hook was handed about it. Nothing is cut or
/// scrolled by itself.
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

  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.cardLines) private var lines

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(isOnItsSide ? ChatAllowWords.wordsForClaudeOnItsSide : ChatAllowWords.wordsForClaude)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        CardFieldRow(name: ChatAllowWords.wordsForClaude, words: words, takesWords: true) {
          if isOnItsSide { deny }
        }
      }
      if card.hasRefusalWords {
        Text(ChatAllowWords.wordsStand(for: card.request))
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      layout {
        if !isOnItsSide { deny }
        Button(ChatAllowWords.button(.allow)) { send(.allowTapped) }
          .buttonStyle(.bordered)
          .disabled(!mayAllow)
          .help(isHeldForUnshownLines ? ChatAllowWords.unshown : ChatAllowWords.help(.allow, about: card.request))
          .waitsForEveryLine(in: lines)
          .background {
            ChatAnswerSight(part: .lastButton, waitsForEveryLine: true, id: card.request.id, send: send)
          }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
      UnshownWords(isTheOnlyReason: !card.hasRefusalWords)
    }
  }

  private var deny: some View {
    Button {
      send(.denyTapped)
    } label: {
      CardFieldButtonWords(words: ChatAllowWords.button(card.refusal))
    }
    .buttonStyle(.bordered)
    .disabled(!mayDeny)
    .help(ChatAllowWords.help(card.refusal, about: card.request))
  }

  private var isOnItsSide: Bool { height == .compact }

  private var isHeldForUnshownLines: Bool { lines?.unshown.isTold == true && !card.hasRefusalWords }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
  }

  private var words: Binding<String> { Binding(get: { card.refusalWords }, set: { send(.refusalWordsChanged($0)) }) }
}
