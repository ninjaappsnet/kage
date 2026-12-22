import ComposableArchitecture
import SwiftUI

/// What Claude asks in the chat on screen: a card with its questions, or what it waits for in the terminal.
struct ChatAnswerSlot: View {
  @Bindable var projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  let onOpenTerminal: () -> Void
  @ScaledMetric private var tallest = 380.0

  var body: some View {
    let answers = projects.chatAnswer
    if let card = answers.card(in: tab) {
      ScrollView {
        ChatAnswerCard(
          card: card, tap: answers.tap(on: card.request.id),
          mayChoose: answers.mayChoose && answers.tap(on: card.request.id)?.says != .unknown,
          mayAnswer: answers.mayAnswer(card), send: { projects.send(.chatAnswer($0)) })
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: tallest)
      .fixedSize(horizontal: false, vertical: true)
      .background(.bar)
      .overlay(alignment: .top) { Divider() }
      .task(id: card.request.id) { projects.send(.chatAnswer(.cardShown(card.request.id))) }
    } else if let waiting = answers.waiting(in: tab) {
      ChatAnswerWaiting(waiting: waiting, onOpenTerminal: onOpenTerminal)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
  }
}

private struct ChatAnswerCard: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayChoose: Bool
  let mayAnswer: Bool
  let send: (ChatAnswerAction) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(Array(card.request.questions.enumerated()), id: \.offset) { index, question in
        QuestionView(
          question: question, choice: card.picks[index], isEnabled: mayChoose,
          onPick: { send(.optionTapped(question: index, label: $0)) },
          onOwnWords: { send(.ownWordsChanged(question: index, $0)) })
      }
      if card.picks.contains(where: { !$0.labels.isEmpty || $0.own != nil }) { told }
      footer
    }
    .chatWidth()
    .padding(.vertical, 12)
  }

  private var told: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Claude will be told")
        .font(.caption)
        .foregroundStyle(.secondary)
      ForEach(Array(zip(card.request.questions, card.picks).enumerated()), id: \.offset) { _, pair in
        VisibleText(pair.0.text + " " + Self.said(pair.1))
          .font(.subheadline)
      }
    }
  }

  private static func said(_ choice: ClaudeChoice) -> String {
    (choice.labels + [choice.own].compactMap(\.self)).joined(separator: ", ")
  }

  @ViewBuilder private var footer: some View {
    if !card.isLive {
      HStack {
        Text(ChatAnswerWords.gone)
          .font(.subheadline)
        Spacer(minLength: 0)
        Button("Done") { send(.putAwayTapped) }
          .buttonStyle(.bordered)
          .help("Put this card away")
      }
      if let tap { status(tap.says) }
    } else {
      HStack(spacing: 12) {
        if let tap { status(tap.says) }
        Spacer(minLength: 0)
        if let tap, tap.says == .unknown {
          Button("Send Again") { send(.sendAgainTapped(tap.id)) }
            .buttonStyle(.bordered)
            .help("Send the same answer again")
        }
        if tap.map({ $0.says.isDone && $0.says != .unknown }) ?? true {
          Button("Send to Claude") { send(.sendTapped) }
            .buttonStyle(.borderedProminent)
            .disabled(!mayAnswer)
            .help("Send these answers to Claude")
        }
      }
    }
  }

  private func status(_ says: ChatAnswerState.Says) -> some View {
    HStack(spacing: 8) {
      if says == .sending { ProgressView().controlSize(.small) }
      Text(says.words)
        .font(.subheadline)
        .foregroundStyle(says == .sent ? .primary : .secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

private struct QuestionView: View {
  let question: ClaudeQuestion
  let choice: ClaudeChoice
  let isEnabled: Bool
  let onPick: (String) -> Void
  let onOwnWords: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        VisibleText(question.header)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer(minLength: 0)
        Text(question.allowsSeveral ? "Choose any" : "Choose one")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      VisibleText(question.text)
        .font(.headline)
      ForEach(question.options, id: \.label) { option in
        Button {
          onPick(option.label)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: mark(option))
              .foregroundStyle(choice.labels.contains(option.label) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
              VisibleText(option.label)
              VisibleText(option.description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(ChatAnswerWords.plain(option.label))
        .accessibilityHint(ChatAnswerWords.plain(option.description))
        .accessibilityAddTraits(choice.labels.contains(option.label) ? .isSelected : [])
      }
      TextField("Your own words", text: ownWords, axis: .vertical)
        .textFieldStyle(.roundedBorder)
        .disabled(!isEnabled)
        .accessibilityLabel("Your own words")
    }
  }

  private var ownWords: Binding<String> { Binding(get: { choice.own ?? "" }, set: onOwnWords) }

  private func mark(_ option: ClaudeQuestion.Option) -> String {
    let isPicked = choice.labels.contains(option.label)
    return question.allowsSeveral
      ? (isPicked ? "checkmark.square.fill" : "square") : (isPicked ? "largecircle.fill.circle" : "circle")
  }
}

/// Claude asks something only its terminal can answer: what it is, Claude's own short words, and the terminal.
private struct ChatAnswerWaiting: View {
  let waiting: ClaudeWaiting
  let onOpenTerminal: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(waiting.kind.words)
        .font(.subheadline.weight(.semibold))
      if let words = waiting.words {
        Text("Claude's words, shortened")
          .font(.caption)
          .foregroundStyle(.secondary)
        VisibleText(words)
          .font(.subheadline.monospaced())
      }
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .chatWidth()
    .padding(.vertical, 12)
  }
}

/// Text from Claude with every hidden and direction character drawn as its code, also for VoiceOver.
private struct VisibleText: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(Self.drawn(text))
      .accessibilityLabel(ChatAnswerWords.plain(text))
  }

  private static func drawn(_ text: String) -> AttributedString {
    ChatAnswerWords.visible(text).reduce(into: AttributedString()) { drawn, piece in
      var part = AttributedString(piece.text)
      if piece.isHidden {
        part.foregroundColor = .secondary
        part.font = .caption.monospaced()
      }
      drawn += part
    }
  }
}
