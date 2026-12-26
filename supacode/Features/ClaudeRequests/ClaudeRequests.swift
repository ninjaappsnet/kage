import Combine
import Foundation
import Sharing

@MainActor
final class ClaudeRequests {
  static let shared = ClaudeRequests.followingTheSwitches()
  private static let rememberedTaps = 500

  private enum Content {
    case questions(ClaudeQuestions)
    case command
    case change(isAsShown: () -> Bool)
    case plan

    var kind: ClaudeRequestKind {
      switch self {
      case .questions: .question
      case .command: .command
      case .change: .change
      case .plan: .plan
      }
    }

    func takes(_ answer: ClaudeRequestAnswer.Content) -> Bool {
      switch (self, answer) {
      case (.questions(let questions), .choices(let choices)): questions.answered(with: choices) != nil
      case (.command, .decision(let decision)), (.change, .decision(let decision)): decision.isSayable
      case (.plan, _): ClaudePlan.words(in: answer) != nil
      default: false
      }
    }
  }

  private struct Open {
    var request: ClaudeRequest
    var content: Content
    var tab: UUID
    var hook: ClaudeHookConnection
  }

  private struct Answered {
    var request: UUID
    var tap: UUID
    var reply: ClaudeAnswerReply
  }

  private let isOn: () -> Bool
  private let allowsCommands: () -> Bool
  private let allowsChanges: () -> Bool
  private let sendsPlansBack: () -> Bool
  private var open: [Open] = []
  private var answered: [Answered] = []
  private var switchedOff: AnyCancellable?

  init(
    isOn: @escaping () -> Bool, allowsCommands: @escaping () -> Bool = { false },
    allowsChanges: @escaping () -> Bool = { false }, sendsPlansBack: @escaping () -> Bool = { false }
  ) {
    self.isOn = isOn
    self.allowsCommands = allowsCommands
    self.allowsChanges = allowsChanges
    self.sendsPlansBack = sendsPlansBack
  }

  nonisolated deinit {}

  static func followingTheSwitches() -> ClaudeRequests {
    @Shared(.answersClaudeFromDevices) var isOn
    @Shared(.allowsClaudesCommandsFromDevices) var allowsCommands
    @Shared(.allowsClaudesChangesFromDevices) var allowsChanges
    @Shared(.sendsClaudesPlansBackFromDevices) var sendsPlansBack
    let (answers, commands, changes, plans) = ($isOn, $allowsCommands, $allowsChanges, $sendsPlansBack)
    let requests = ClaudeRequests(
      isOn: { answers.wrappedValue }, allowsCommands: { commands.wrappedValue },
      allowsChanges: { changes.wrappedValue }, sendsPlansBack: { plans.wrappedValue })
    requests.switchedOff = $isOn.publisher
      .merge(with: $allowsCommands.publisher, $allowsChanges.publisher, $sendsPlansBack.publisher)
      .filter { !$0 }
      .receive(on: DispatchQueue.main)
      .sink { [weak requests] _ in
        MainActor.assumeIsolated { requests?.closeWhatIsSwitchedOff() }
      }
    return requests
  }

  var mayAnswer: Bool { mayAnswer(.question) }

  var mayAnswerCommands: Bool { mayAnswer(.command) }

  func mayAnswer(_ kind: ClaudeRequestKind) -> Bool {
    switch kind {
    case .question: isOn()
    case .command: allowsCommands()
    case .change: allowsChanges()
    case .plan: sendsPlansBack()
    }
  }

  func ask(id: UUID, tab: UUID, input: Data, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.question), let content = ClaudeQuestions(input: input) else { return false }
    return keep(ClaudeRequest(id: id, questions: content.questions), .questions(content), tab, hook)
  }

  func ask(id: UUID, tab: UUID, command: ClaudeCommand, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.command) else { return false }
    return keep(ClaudeRequest(id: id, command: command), .command, tab, hook)
  }

  func ask(id: UUID, tab: UUID, change: ClaudeChangeAccess, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.change) else { return false }
    return keep(ClaudeRequest(id: id, change: change.change), .change(isAsShown: change.isAsShown), tab, hook)
  }

  /// The hook looked at the plan before; Kage lists none a card can't show whole all the same.
  func ask(id: UUID, tab: UUID, plan: ClaudePlan, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.plan), !plan.isBlank, !plan.isTooLong else { return false }
    return keep(ClaudeRequest(id: id, plan: plan), .plan, tab, hook)
  }

  private func keep(
    _ request: ClaudeRequest, _ content: Content, _ tab: UUID, _ hook: ClaudeHookConnection
  ) -> Bool {
    letGoOfWhatIsOver()
    guard !open.contains(where: { $0.request.id == request.id }),
      !answered.contains(where: { $0.request == request.id })
    else { return false }
    open.append(Open(request: request, content: content, tab: tab, hook: hook))
    return true
  }

  /// Commands, changes and plans only for an app that asked for them: one from before can't read a list that holds one.
  func list(
    tab: UUID, withCommands: Bool = false, withChanges: Bool = false, withPlans: Bool = false
  ) -> [ClaudeRequest] {
    letGoOfWhatIsOver()
    return open.filter { request in
      guard request.tab == tab else { return false }
      return switch request.content.kind {
      case .question: true
      case .command: withCommands
      case .change: withChanges
      case .plan: withPlans
      }
    }
    .map(\.request)
  }

  func answer(_ answer: ClaudeRequestAnswer, tab: UUID) -> ClaudeAnswerReply {
    letGoOfWhatIsOver()
    if let earlier = answered.first(where: { $0.request == answer.request }) {
      guard earlier.tap != answer.tap else { return earlier.reply }
      return earlier.reply == .changed ? .closed : .other
    }
    guard let index = open.firstIndex(where: { $0.request.id == answer.request && $0.tab == tab }) else {
      return .closed
    }
    guard open[index].content.takes(answer.content) else { return .refused }
    let reply = handOver(answer, to: open.remove(at: index))
    answered.append(Answered(request: answer.request, tap: answer.tap, reply: reply))
    answered.removeFirst(max(0, answered.count - Self.rememberedTaps))
    return reply
  }

  /// An allowance is for the file on the card. The look at the file and the hand-over are one step, so that nothing of
  /// Kage's comes between them.
  private func handOver(_ answer: ClaudeRequestAnswer, to request: Open) -> ClaudeAnswerReply {
    if case .change(let isAsShown) = request.content, answer.decision == .allow, !isAsShown() {
      request.hook.close()
      return .changed
    }
    request.hook.answer(answer)
    return .sent
  }

  func closeAll() { close { _ in true } }

  private func closeWhatIsSwitchedOff() { close { !mayAnswer($0.content.kind) } }

  private func letGoOfWhatIsOver() {
    closeWhatIsSwitchedOff()
    close { !$0.hook.isThere() }
  }

  private func close(_ isOver: (Open) -> Bool) {
    let closed = open.filter(isOver)
    open.removeAll { request in closed.contains { $0.request.id == request.request.id } }
    closed.forEach { $0.hook.close() }
  }
}
