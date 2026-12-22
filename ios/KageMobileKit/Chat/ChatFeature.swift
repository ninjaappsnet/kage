import ComposableArchitecture
import Foundation

/// The chat of the tab on screen: what one Mac sends about its conversation, modelled in formal/ios-chat/Chat.tla.
@Reducer
public struct ChatFeature {
  struct Place: Equatable, Sendable {
    var tab: MacSnapshot.Tab.ID
    /// Nil while no Claude runs in the tab.
    var session: String?
    /// The Mac says why Claude isn't ready instead of refusing.
    var reportsStart = false
  }

  public struct Surroundings: Equatable, Sendable {
    var link: MacConnectionFeature.OpenLink?
    /// Nil while no chat is on screen.
    var place: Place?
    var snapshotsAsked = 0
    /// How many snapshots had been asked for when the latest one came.
    var snapshotsAnswered = 0
  }

  struct Channel: Equatable, Sendable {
    var number: Int
    var session: String
    var chat: MacChat
    var hasOpened = false

    static func == (first: Self, second: Self) -> Bool {
      first.number == second.number && first.hasOpened == second.hasOpened
    }
  }

  public struct ChannelFrame: Equatable, Sendable {
    var channel: Int
    var frame: DeviceChatFrame
  }

  public struct ChannelEnd: Equatable, Sendable {
    var channel: Int
    var problem: Problem
  }

  enum Problem: Equatable, Sendable {
    case ended
    case unreadable
    case kageTooOld
    case noClaude
    case refused(String)
    case failed
  }

  struct StepDetails: Equatable, Sendable {
    struct Question: Equatable, Sendable {
      var resultAt: DeviceChatEntry.ID?
    }

    var question: Question?
    var isAnswered = false
    var shown: DeviceChatDetails?
  }

  @ObservableState
  public struct State: Equatable {
    var surroundings = Surroundings()
    var channelsOpened = 0
    var channel: Channel?
    var rows: ChatRows?
    var isAskingForOlder = false
    var problem: Problem?
    /// Why the session's Claude isn't ready, as the open channel said last.
    var start: DeviceClaudeStart?
    /// Set when a channel ended by itself: how many snapshots had been asked for by then.
    var endedAfterSnapshot: Int?
    var openSteps: Set<String> = []
    var details: [String: StepDetails] = [:]

    public init() {}

    fileprivate var mayOpenAgain: Bool {
      guard let endedAfterSnapshot else { return true }
      return problem != .kageTooOld && endedAfterSnapshot < surroundings.snapshotsAnswered
    }
  }

  public enum Action: Sendable {
    case surroundingsChanged(Surroundings)
    case frame(ChannelFrame)
    case channelEnded(ChannelEnd)
    case olderWanted
    case stepTapped(String)
  }

  private enum CancelID { case channel }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .surroundingsChanged(let surroundings):
        return move(to: surroundings, &state)

      case .frame(let sent):
        guard sent.channel == state.channel?.number else { return .none }
        return take(sent.frame, &state)

      case .channelEnded(let end):
        guard end.channel == state.channel?.number else { return .none }
        endChannel(&state, end.problem)
        return .none

      case .olderWanted:
        askForOlder(&state)
        return .none

      case .stepTapped(let step):
        if state.openSteps.remove(step) == nil { state.openSteps.insert(step) }
        askForDetails(&state)
        return .none
      }
    }
  }

  private func move(to surroundings: Surroundings, _ state: inout State) -> Effect<Action> {
    let before = state.surroundings
    let channels = state.channelsOpened
    state.surroundings = surroundings
    if surroundings.place?.tab != before.place?.tab {
      state = State(surroundings, channelsOpened: channels)
    } else if surroundings.link != before.link {
      leaveChannel(&state)
      if state.problem != .ended { state.endedAfterSnapshot = nil }
      if state.problem != .ended, state.problem != .unreadable { state.problem = nil }
    } else if let session = surroundings.place?.session, let open = state.channel?.session, session != open {
      leaveChannel(&state)
    }
    let opening = openChannel(&state)
    return state.channel == nil ? .cancel(id: CancelID.channel) : opening
  }

  private func openChannel(_ state: inout State) -> Effect<Action> {
    guard state.channel == nil, state.mayOpenAgain, let link = state.surroundings.link?.link,
      let place = state.surroundings.place, let session = place.session
    else { return .none }
    state.channelsOpened += 1
    state.endedAfterSnapshot = nil
    let chat = link.chat(session, state.rows?.lastRow, place.reportsStart)
    let channel = Channel(number: state.channelsOpened, session: session, chat: chat)
    state.channel = channel
    return .run { send in
      for try await frame in channel.chat.frames {
        await send(.frame(ChannelFrame(channel: channel.number, frame: frame)))
      }
      await send(.channelEnded(ChannelEnd(channel: channel.number, problem: .failed)))
    } catch: { error, send in
      await send(.channelEnded(ChannelEnd(channel: channel.number, problem: Problem(error))))
    }
    .cancellable(id: CancelID.channel, cancelInFlight: true)
  }

  private func leaveChannel(_ state: inout State) {
    state.channel = nil
    state.start = nil
    state.isAskingForOlder = false
    forgetUnansweredQuestions(&state)
  }

  private func forgetUnansweredQuestions(_ state: inout State) {
    for (step, details) in state.details where !details.isAnswered { state.details[step]?.question = nil }
  }

  private func endChannel(_ state: inout State, _ problem: Problem) {
    leaveChannel(&state)
    state.endedAfterSnapshot = state.surroundings.snapshotsAsked
    if state.problem != .ended, state.problem != .unreadable { state.problem = problem }
  }

  private func take(_ frame: DeviceChatFrame, _ state: inout State) -> Effect<Action> {
    switch frame {
    case .opened(let page): open(page, &state)
    case .added(let page):
      guard state.rows?.added(page) == true else {
        endChannel(&state, .failed)
        return .cancel(id: CancelID.channel)
      }
    case .older(let page):
      state.isAskingForOlder = false
      let before = state.rows
      state.rows?.older(page)
      if let rows = state.rows, rows.from != before?.from, rows.lines.count == before?.lines.count {
        askForOlder(&state)
      }
    case .details(let details):
      guard details.conversation == state.rows?.conversation else { return .none }
      state.details[details.toolUseID]?.shown = details
      state.details[details.toolUseID]?.isAnswered = true
    case .starting(let start):
      state.start = start
      if state.problem != .ended { state.problem = nil }
      return .none
    case .unreadable:
      state.rows = nil
      state.isAskingForOlder = false
      state.problem = .unreadable
    case .ended:
      state.problem = .ended
      endChannel(&state, .ended)
      return .cancel(id: CancelID.channel)
    }
    askForDetails(&state)
    return .none
  }

  private func open(_ page: DeviceChatPage, _ state: inout State) {
    state.channel?.hasOpened = true
    state.start = nil
    state.problem = nil
    state.isAskingForOlder = false
    if page.conversation != state.rows?.conversation { (state.openSteps, state.details) = ([], [:]) }
    forgetUnansweredQuestions(&state)
    if state.rows == nil { state.rows = ChatRows(page) } else { state.rows?.opened(page) }
    if state.rows?.lines.isEmpty == true { askForOlder(&state) }
  }

  private func askForOlder(_ state: inout State) {
    guard let channel = state.channel, let rows = state.rows, rows.hasOlder, !state.isAskingForOlder else { return }
    state.isAskingForOlder = true
    channel.chat.ask(.older(conversation: rows.conversation, before: rows.from))
  }

  private func askForDetails(_ state: inout State) {
    guard let channel = state.channel, let rows = state.rows, !state.openSteps.isEmpty else { return }
    for case .step(let step) in rows.lines.map(\.kind) where state.openSteps.contains(step.toolUseID) {
      let question = StepDetails.Question(resultAt: step.resultAt)
      let before = state.details[step.toolUseID]
      guard before?.question != question else { continue }
      state.details[step.toolUseID] = StepDetails(question: question, shown: before?.shown)
      channel.chat.ask(
        .details(
          conversation: rows.conversation, toolUseID: step.toolUseID, stepAt: step.stepAt, resultAt: step.resultAt))
    }
  }
}

extension ChatFeature.State {
  fileprivate init(_ surroundings: ChatFeature.Surroundings, channelsOpened: Int) {
    (self.surroundings, self.channelsOpened) = (surroundings, channelsOpened)
  }
}

extension ChatFeature.Problem {
  init(_ error: any Error) {
    self =
      switch error {
      case SessionWatchProblem.refused(_, DeviceGateRefusal.unknownAction.message): .kageTooOld
      case SessionWatchProblem.refused(_, DeviceGateRefusal.unknownTarget.message): .noClaude
      case SessionWatchProblem.refused(_, let reason) where !reason.isEmpty: .refused(reason)
      case SessionWatchProblem.unreadable: .refused(SessionWatchProblem.unreadable.localizedDescription)
      default: .failed
      }
  }
}
