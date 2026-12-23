import ComposableArchitecture
import SwiftUI

/// What Claude asks in the chat on screen: a card with its questions or its command, or what it waits for in the
/// terminal.
struct ChatAnswerSlot: View {
  @Bindable var projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  /// False while the chat itself tells what Claude waits for.
  var tellsOfWaiting = true
  let onOpenTerminal: () -> Void

  var body: some View {
    let answers = projects.chatAnswer
    if let card = answers.card(in: tab) {
      let tap = answers.tap(on: card.request.id)
      let mayChoose = answers.mayChoose
      let mayAnswer = answers.mayAnswer(card)
      let mayDeny = answers.mayDecide(card.refusal, on: card)
      let mayAllow = answers.mayDecide(.allow, on: card)
      VStack(spacing: 0) {
        ScrollViewReader { scroll in
          ScrollView {
            ChatAnswerCard(
              card: card, tap: tap, mayChoose: mayChoose, mayAnswer: mayAnswer, mayDeny: mayDeny, mayAllow: mayAllow,
              send: { projects.send(.chatAnswer($0)) },
              onTypedLine: { scroll.scrollTo(TypedLine(question: $0)) })
          }
          .id(card.request.id)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: card.view)
        if !card.isLive {
          ClosedCardFoot(ending: ChatAnswerWords.ending(after: tap)) { projects.send(.chatAnswer(.putAwayTapped)) }
            .layoutPriority(1)
        }
      }
      .background(.bar)
      .overlay(alignment: .top) { Divider() }
      .background {
        ChatAnswerSight(id: card.request.id) { projects.send(.chatAnswer($0)) }
      }
    } else if tellsOfWaiting, let waiting = answers.waiting(in: tab) {
      ScrollView { ChatAnswerWaiting(waiting: waiting, onOpenTerminal: onOpenTerminal) }
        .scrollBounceBehavior(.basedOnSize)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
  }
}

/// Below what scrolls, so a card taller than its room says what became of it, and is put away, from wherever it was
/// read. Where even the foot gets less room than its words need, as over a keyboard in large text, they scroll.
private struct ClosedCardFoot: View {
  let ending: String
  let onDone: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        words.lineLimit(1)
        Spacer(minLength: 0)
        done
      }
      VStack(alignment: .leading, spacing: 8) {
        ViewThatFits(in: .vertical) {
          whole
          ScrollView { whole.frame(maxWidth: .infinity, alignment: .leading) }
        }
        done.frame(maxWidth: .infinity, alignment: .trailing)
          .layoutPriority(1)
      }
    }
    .chatWidth()
    .padding(.vertical, 12)
    .overlay(alignment: .top) { Divider() }
  }

  private var words: some View {
    Text(ending)
      .font(.subheadline)
  }

  private var whole: some View { words.fixedSize(horizontal: false, vertical: true) }

  private var done: some View {
    Button("Done", action: onDone)
      .buttonStyle(.bordered)
      .help("Put this card away")
  }
}

/// Where the last line of a question's own words ends.
struct TypedLine: Hashable {
  let question: Int
}

private struct ChatAnswerCard: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayChoose: Bool
  let mayAnswer: Bool
  let mayDeny: Bool
  let mayAllow: Bool
  let send: @MainActor (ChatAnswerAction) -> Void
  /// The own words of this question got a line more or less.
  let onTypedLine: (Int) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let command = card.request.command { ClaudeCommandView(command: command) }
      ForEach(Array(card.request.questions.enumerated()), id: \.offset) { index, question in
        QuestionView(
          question: question, choice: card.picks[index], isEnabled: mayChoose,
          onPick: { send(.optionTapped(question: index, label: $0)) },
          onOwnWords: { send(.ownWordsChanged(question: index, $0)) }, onTypedLine: { onTypedLine(index) },
          typedLine: TypedLine(question: index))
      }
      if card.isLive, let tap { status(tap.says) }
      if card.picks.contains(where: { !$0.labels.isEmpty || $0.own != nil }) { told }
      if let decision = tap?.answer.decision, !mayChoose { decided(decision) }
      if card.isLive { buttons }
    }
    .chatWidth()
    .padding(.vertical, 12)
  }

  private var told: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(toldHeading)
        .font(.caption)
        .foregroundStyle(.secondary)
      ForEach(Array(zip(card.request.questions, card.picks).enumerated()), id: \.offset) { _, pair in
        VisibleText(pair.0.text + " " + Self.said(pair.1))
          .font(.subheadline)
      }
    }
  }

  private func decided(_ decision: ClaudeDecision) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(toldHeading)
        .font(.caption)
        .foregroundStyle(.secondary)
      VisibleText(ChatAllowWords.said(decision))
        .font(.subheadline)
    }
  }

  private var toldHeading: String {
    if mayChoose || mayGoAgain != nil { return "Claude will be told" }
    return tap == nil ? "Not sent" : "Your answer"
  }

  /// The tap that Send Again sends once more.
  private var mayGoAgain: ChatAnswerState.Tap? { card.isLive && tap?.says == .unknown ? tap : nil }

  private static func said(_ choice: ClaudeChoice) -> String {
    (choice.labels + [choice.own].compactMap(\.self)).joined(separator: ", ")
  }

  @ViewBuilder private var buttons: some View {
    if let mayGoAgain {
      Button("Send Again") { send(.sendAgainTapped(mayGoAgain.id)) }
        .buttonStyle(.bordered)
        .help("Send the same answer again")
        .background {
          if card.request.command != nil { ChatAnswerSight(part: .lastButton, id: card.request.id, send: send) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    } else if tap.map(\.says.allowsAnotherTap) ?? true, card.request.command != nil {
      ClaudeDecisionButtons(
        card: card, mayDeny: mayDeny, mayAllow: mayAllow, send: send, onTypedLine: { onTypedLine(0) })
    } else if tap.map(\.says.allowsAnotherTap) ?? true {
      Button("Send to Claude") { send(.sendTapped) }
        .buttonStyle(.borderedProminent)
        .disabled(!mayAnswer)
        .help("Send these answers to Claude")
        .frame(maxWidth: .infinity, alignment: .trailing)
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
  let onTypedLine: () -> Void
  let typedLine: TypedLine

  @FocusState private var isTyping: Bool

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
              .accessibilityHidden(true)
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
        .accessibilityAddTraits(choice.labels.contains(option.label) ? .isSelected : [])
      }
      TextField("Your own words", text: ownWords, axis: .vertical)
        .textFieldStyle(.roundedBorder)
        .disabled(!isEnabled)
        .accessibilityLabel("Your own words")
        .focused($isTyping)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in
          if isTyping { onTypedLine() }
        }
        .overlay(alignment: .bottom) { Color.clear.frame(height: 44).id(typedLine) }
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

/// Text from Claude with every hidden and direction character drawn as its code. VoiceOver reads what it draws.
struct VisibleText: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(Self.drawn(text))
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
