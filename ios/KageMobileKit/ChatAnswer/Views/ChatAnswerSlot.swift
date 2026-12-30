import ComposableArchitecture
import SwiftUI

/// What Claude asks in the chat on screen: a card with its questions, its command, its file change or its plan, or what
/// it waits for in the terminal.
struct ChatAnswerSlot: View {
  @Bindable var projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  /// False while the chat itself tells what Claude waits for.
  var tellsOfWaiting = true
  /// A plan waits, and the bar says where it is answered.
  var saysPlanAnswer = false
  var waitingGives = GivingWay.not
  /// The app put the keyboard away a moment ago. An open card keeps its own times.
  var isResting = false
  let onOpenTerminal: () -> Void

  @Environment(\.cardRoom) private var room

  var body: some View {
    let answers = projects.chatAnswer
    if let card = answers.card(in: tab) {
      let tap = answers.tap(on: card.request.id)
      let mayChoose = answers.mayChoose
      let mayAnswer = answers.mayAnswer(card)
      let mayDeny = answers.mayDecide(card.refusal, on: card)
      let mayAllow = answers.mayDecide(.allow, on: card)
      VStack(spacing: 0) {
        CardScroll {
          if card.request.plan != nil {
            ClaudePlanView(
              card: card, tap: tap, mayApprove: answers.mayApprove(card), send: send, onOpenTerminal: onOpenTerminal)
          } else {
            ChatAnswerCard(
              card: card, tap: tap, mayChoose: mayChoose, mayAnswer: mayAnswer, mayDeny: mayDeny, mayAllow: mayAllow,
              send: send)
          }
        }
        .id(card.request.id)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: card.view)
        if card.request.plan != nil {
          ClaudePlanFoot(
            card: card, tap: tap, mayWrite: mayChoose, maySendBack: mayDeny, send: send, onOpenTerminal: onOpenTerminal
          )
          .id(card.request.id)
          .environment(\.isResting, isResting && !card.isLive)
          .layoutPriority(1)
        } else if !card.isLive {
          ClosedCardFoot(ending: ChatAnswerWords.ending(after: tap, on: card.request)) {
            projects.send(.chatAnswer(.putAwayTapped))
          }
          .environment(\.isResting, isResting)
          .layoutPriority(1)
        }
      }
      .background(.bar)
      .overlay(alignment: .top) { Divider() }
      .background {
        ChatAnswerSight(id: card.request.id) { projects.send(.chatAnswer($0)) }
      }
    } else if tellsOfWaiting, let waiting = answers.waiting(in: tab) {
      ChatAnswerWaiting(waiting: waiting, saysPlanAnswer: saysPlanAnswer, onOpenTerminal: onOpenTerminal)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .environment(\.isResting, isResting)
        .gives(waitingGives)
    }
  }

  private func send(_ action: ChatAnswerAction) {
    if action.isATapOnAButton, room?.isTheOneCountedFor == false { return }
    projects.send(.chatAnswer(action))
  }
}

/// Below what scrolls, so a card taller than its room says what became of it, and is put away, from wherever it was
/// read. Where even the foot gets less room than its words need, as over a keyboard in large text, they scroll. On a
/// phone on its side Done stands beside them, because above it they would keep less than a line.
private struct ClosedCardFoot: View {
  let ending: String
  let onDone: () -> Void

  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    let isBeside = height == .compact
    let layout =
      isBeside
      ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        words.lineLimit(1)
        Spacer(minLength: 0)
        done
      }
      layout {
        ViewThatFits(in: .vertical) {
          whole.frame(maxWidth: isBeside ? .infinity : nil, alignment: .leading)
          ScrollView { whole.frame(maxWidth: .infinity, alignment: .leading) }
        }
        done.frame(maxWidth: isBeside ? nil : .infinity, alignment: .trailing)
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
      .restsWithTheBox()
      .help("Put this card away")
  }
}

private struct ChatAnswerCard: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayChoose: Bool
  let mayAnswer: Bool
  let mayDeny: Bool
  let mayAllow: Bool
  let send: @MainActor (ChatAnswerAction) -> Void

  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let command = card.request.command { ClaudeCommandView(command: command) }
      if let change = card.request.change { ClaudeChangeView(change: change) }
      ForEach(Array(card.request.questions.enumerated()), id: \.offset) { index, question in
        QuestionView(
          question: question, choice: card.picks[index], isEnabled: mayChoose,
          onPick: { send(.optionTapped(question: index, label: $0)) },
          onOwnWords: { send(.ownWordsChanged(question: index, $0)) },
          beside: { if sendsBesideTheField, index == card.request.questions.count - 1 { sendToClaude } }
        )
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
        VisibleText(pair.0.text + " " + Self.said(pair.1), .words)
      }
    }
  }

  private func decided(_ decision: ClaudeDecision) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(toldHeading)
        .font(.caption)
        .foregroundStyle(.secondary)
      VisibleText(ChatAllowWords.said(decision, about: card.request), .words)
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
      SendAgainButton(card: card, tap: mayGoAgain, send: send)
    } else if allowsATap, card.request.isDecided {
      ClaudeDecisionButtons(card: card, mayDeny: mayDeny, mayAllow: mayAllow, send: send)
    } else if allowsATap, !sendsBesideTheField {
      sendToClaude
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  private var sendToClaude: some View {
    Button {
      send(.sendTapped)
    } label: {
      CardFieldButtonWords(words: "Send to Claude")
    }
    .buttonStyle(.borderedProminent)
    .disabled(!mayAnswer)
    .help("Send these answers to Claude")
  }

  private var allowsATap: Bool { tap.map(\.says.allowsAnotherTap) ?? true }

  private var sendsBesideTheField: Bool { height == .compact && card.isLive && allowsATap && !card.request.isDecided }

  private func status(_ says: ChatAnswerState.Says) -> some View {
    HStack(spacing: 8) {
      if says == .sending { ProgressView().controlSize(.small) }
      Text(ChatAnswerWords.status(says, on: card.request))
        .font(.subheadline)
        .foregroundStyle(says == .sent || says == .changed ? .primary : .secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

/// Sends a tap once more. An allowance waits for every line of the card, as Allow Once does; a refusal never.
struct SendAgainButton: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap
  let send: @MainActor (ChatAnswerAction) -> Void

  @Environment(\.cardLines) private var lines

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button("Send Again") { send(.sendAgainTapped(tap.id)) }
        .buttonStyle(.bordered)
        .disabled(!card.takes(tap))
        .help(isHeldForUnshownLines ? ChatAllowWords.unshown : "Send the same answer again")
        .waitsForEveryLine(in: isAnAllowance ? lines : nil)
        .background {
          if card.request.isDecided {
            ChatAnswerSight(part: .lastButton, waitsForEveryLine: isAnAllowance, id: card.request.id, send: send)
          }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
      if isAnAllowance { UnshownWords(isTheOnlyReason: true) }
    }
  }

  private var isAnAllowance: Bool { tap.answer.decision == .allow }

  private var isHeldForUnshownLines: Bool { isAnAllowance && lines?.unshown.isTold == true }
}

private struct QuestionView<Beside: View>: View {
  let question: ClaudeQuestion
  let choice: ClaudeChoice
  let isEnabled: Bool
  let onPick: (String) -> Void
  let onOwnWords: (String) -> Void
  @ViewBuilder let beside: Beside

  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        VisibleText(question.header, .heading)
          .foregroundStyle(.secondary)
        Spacer(minLength: 0)
        Text(question.allowsSeveral ? "Choose any" : "Choose one")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      VisibleText(question.text, .question)
      ForEach(question.options, id: \.label) { option in
        Button {
          onPick(option.label)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: mark(option))
              .foregroundStyle(choice.labels.contains(option.label) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              VisibleText(option.label, .option)
              VisibleText(option.description, .words)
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
      if height == .compact {
        Text(Self.ownWordsName)
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
      CardFieldRow(
        name: Self.ownWordsName, prompt: height == .compact ? "" : Self.ownWordsName, words: ownWords,
        takesWords: isEnabled
      ) { beside }
    }
  }

  private static var ownWordsName: String { "Your own words" }

  private var ownWords: Binding<String> { Binding(get: { choice.own ?? "" }, set: onOwnWords) }

  private func mark(_ option: ClaudeQuestion.Option) -> String {
    let isPicked = choice.labels.contains(option.label)
    return question.allowsSeveral
      ? (isPicked ? "checkmark.square.fill" : "square") : (isPicked ? "largecircle.fill.circle" : "circle")
  }
}

/// Claude asks something only its terminal can answer: what it is, Claude's own short words, and the terminal, which
/// stands below what scrolls.
private struct ChatAnswerWaiting: View {
  let waiting: ClaudeWaiting
  let saysPlanAnswer: Bool
  let onOpenTerminal: () -> Void

  private struct Seen: Equatable {
    var waiting: ClaudeWaiting
    var view: UUID?
  }

  @State private var id = UUID()
  @State private var view: UUID?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ScrollView { words }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: Seen(waiting: waiting, view: view))
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.borderedProminent)
        .layoutPriority(1)
        .chatWidth()
    }
    .padding(.vertical, 12)
    .background {
      ChatAnswerSight(id: id) { sight in
        if case .cardShown(_, let view) = sight { self.view = view } else { view = nil }
      }
    }
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(waiting.kind.words)
        .font(.subheadline.weight(.semibold))
      if saysPlanAnswer { ChatPlanWords() }
      if let reason = waiting.reason {
        Text(reason.words)
          .font(.subheadline)
      }
      if let words = waiting.words {
        Text("Claude's words, shortened")
          .font(.caption)
          .foregroundStyle(.secondary)
        VisibleText(words, .folder)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .chatWidth()
  }
}
