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
    case plan(ClaudePlanApprovalAccess?)

    var kind: ClaudeRequestKind {
      switch self {
      case .questions: .question
      case .command: .command
      case .change: .change
      case .plan: .plan
      }
    }

    /// What an allowance is for must be as the card shows it.
    var isAsShown: () -> Bool {
      switch self {
      case .questions, .command: { true }
      case .change(let isAsShown): isAsShown
      case .plan(let access): access?.isAsShown ?? { false }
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
  private let modeAfterApproval: () -> ClaudeModeAfterPlan?
  private let isTried: (_ version: String) -> Bool
  private var open: [Open] = []
  private var answered: [Answered] = []
  /// Taps to approve that weren't passed on while their plan stayed open. They stay refused, whatever holds later.
  private var refusedApprovals: [Answered] = []
  private var switchedOff: AnyCancellable?

  init(
    isOn: @escaping () -> Bool, allowsCommands: @escaping () -> Bool = { false },
    allowsChanges: @escaping () -> Bool = { false }, sendsPlansBack: @escaping () -> Bool = { false },
    modeAfterApproval: @escaping () -> ClaudeModeAfterPlan? = { nil },
    isTried: @escaping (_ version: String) -> Bool = { _ in false }
  ) {
    self.isOn = isOn
    self.allowsCommands = allowsCommands
    self.allowsChanges = allowsChanges
    self.sendsPlansBack = sendsPlansBack
    self.modeAfterApproval = modeAfterApproval
    self.isTried = isTried
  }

  nonisolated deinit {}

  static func followingTheSwitches(
    isTried: @escaping (_ version: String) -> Bool = { ClaudePlanApprovalAccess.triedVersions().contains($0) }
  ) -> ClaudeRequests {
    @Shared(.answersClaudeFromDevices) var isOn
    @Shared(.allowsClaudesCommandsFromDevices) var allowsCommands
    @Shared(.allowsClaudesChangesFromDevices) var allowsChanges
    @Shared(.sendsClaudesPlansBackFromDevices) var sendsPlansBack
    @Shared(.approvesClaudesPlansFromDevices) var approvesPlans
    @Shared(.claudesModeAfterApproval) var modeAfterApproval
    let (approves, mode) = ($approvesPlans, $modeAfterApproval)
    let (answers, commands, changes, plans) = ($isOn, $allowsCommands, $allowsChanges, $sendsPlansBack)
    let requests = ClaudeRequests(
      isOn: { answers.wrappedValue }, allowsCommands: { commands.wrappedValue },
      allowsChanges: { changes.wrappedValue }, sendsPlansBack: { plans.wrappedValue },
      modeAfterApproval: { approves.wrappedValue ? mode.wrappedValue : nil }, isTried: isTried)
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

  var mayApprovePlans: Bool { mayAnswer(.plan) && modeAfterApproval() != nil }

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
  func ask(
    id: UUID, tab: UUID, plan: ClaudePlan, access: ClaudePlanApprovalAccess? = nil, from hook: ClaudeHookConnection
  ) -> Bool {
    guard mayAnswer(.plan), !plan.isBlank, !plan.isTooLong else { return false }
    return keep(ClaudeRequest(id: id, plan: plan), .plan(access), tab, hook)
  }

  private func approval(of request: Open) -> ClaudePlanApproval? {
    guard case .plan(let access) = request.content, mayAnswer(.plan), let mode = modeAfterApproval() else { return nil }
    guard let access else { return .onlyOnTheMac }
    let isUntried = mode.needsATriedVersion && access.version.map(isTried) != true
    return isUntried ? .untried(version: access.version) : .offered(mode)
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
    tab: UUID, withCommands: Bool = false, withChanges: Bool = false, withPlans: Bool = false,
    withApprovals: Bool = false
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
    .map { withApprovals ? withWhetherItCanBeApproved($0) : $0.request }
  }

  private func withWhetherItCanBeApproved(_ open: Open) -> ClaudeRequest {
    guard case .plan(var plan) = open.request.content else { return open.request }
    plan.approval = approval(of: open)
    return ClaudeRequest(id: open.request.id, plan: plan)
  }

  func answer(_ answer: ClaudeRequestAnswer, tab: UUID) -> ClaudeAnswerReply {
    letGoOfWhatIsOver()
    if let earlier = refusedApprovals.first(where: { $0.request == answer.request && $0.tap == answer.tap }) {
      return earlier.reply
    }
    if let earlier = answered.first(where: { $0.request == answer.request }) {
      guard earlier.tap != answer.tap else { return earlier.reply }
      return earlier.reply == .changed ? .closed : .other
    }
    guard let index = open.firstIndex(where: { $0.request.id == answer.request && $0.tab == tab }) else {
      return .closed
    }
    if let mode = answer.mode {
      if let refusal = refusal(of: mode, for: open[index]) {
        remember(Answered(request: answer.request, tap: answer.tap, reply: refusal), in: &refusedApprovals)
        return refusal
      }
    } else if !open[index].content.takes(answer.content) {
      return .refused
    }
    let reply = handOver(answer, to: open.remove(at: index))
    remember(Answered(request: answer.request, tap: answer.tap, reply: reply), in: &answered)
    if answer.mode != nil, reply == .sent { close { $0.tab == tab && $0.content.kind == .plan } }
    return reply
  }

  /// Nil when the plan can be approved with that mode, but for the look at its file.
  private func refusal(of mode: ClaudeModeAfterPlan, for request: Open) -> ClaudeAnswerReply? {
    guard request.content.kind == .plan, mayApprovePlans else { return .refused }
    guard mode == modeAfterApproval() else { return .otherMode }
    return approval(of: request) == .offered(mode) ? nil : .refused
  }

  private func remember(_ tap: Answered, in taps: inout [Answered]) {
    taps.append(tap)
    taps.removeFirst(max(0, taps.count - Self.rememberedTaps))
  }

  /// An allowance is for the file, or the plan, on the card. The look at the file and the hand-over are one step, so
  /// that nothing of Kage's comes between them.
  private func handOver(_ answer: ClaudeRequestAnswer, to request: Open) -> ClaudeAnswerReply {
    if answer.decision == .allow, !request.content.isAsShown() {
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
