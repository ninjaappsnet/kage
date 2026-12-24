/// Where the chat says that a plan, which only the terminal can answer, waits for its answer.
enum ChatPlanLine: Equatable {
  /// In the bar at the message box, with what Claude waits for.
  case bar
  /// Under the line of the plan's step.
  case step(ChatLine.ID)

  static let words =
    "Answer this plan in the terminal. Each choice there also decides what Claude may do without asking."

  /// Nil while no plan waits. A plan waits when its step ends the conversation without a result, Claude is there and
  /// running, and the Mac, where it has said what Claude waits for, says that it waits.
  static func place(
    after conversation: [ChatLine], _ mac: MacConnectionFeature.State, _ answers: ChatAnswerState,
    in tab: ProjectsFeature.OpenTab
  ) -> ChatPlanLine? {
    guard let last = conversation.last, case .step(let step) = last.kind, step.name == "ExitPlanMode",
      step.resultAt == nil, mac.chat.start == nil, mac.chat.problem != .ended, mac.chat.problem != .noClaude
    else { return nil }
    if let listed = answers.listed, listed.tab == tab, listed.list.waiting == nil { return nil }
    return answers.waiting(in: tab) == nil ? .step(last.id) : .bar
  }
}
