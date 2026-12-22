import ComposableArchitecture
import Foundation

/// Follows what Claude asks in the chat on screen and sends the answers over the typing connection, modelled in
/// formal/ios-chat-answer/Answer.tla.
struct ChatAnswerPresenter: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action

  /// A card takes no tap before it has been on the screen, with nothing over it, this long: a finger already on its way
  /// lands first.
  static let settling: Duration = .milliseconds(700)

  private enum CancelID: Hashable {
    case channel
    case settling
  }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      let answering: Effect<Action> =
        switch action {
        case .chatAnswer(let action): take(action, &state)
        case .typing(.delegate(.actionAnswered(let id, let result))): hear(result, about: id, &state)
        case .forgetFinished(let mac, .success): forget(mac, &state)
        default: .none
        }
      return .merge(answering, follow(&state))
    }
  }

  private func take(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .listed(let listed):
      guard let channel = state.chatAnswer.channel, channel.number == listed.channel else { return .none }
      state.chatAnswer.take(listed.list, on: channel.place)
      return .none
    case .channelEnded(let channel, let isFinal):
      return end(channel, isFinal: isFinal, &state)
    case .cardShown, .cardHidden, .cardSettled:
      return watch(action, &state)
    case .optionTapped(let question, let label):
      guard state.chatAnswer.mayChoose else { return .none }
      state.chatAnswer.card?.pick(label, in: question)
      return .send(.typing(.used))
    case .ownWordsChanged(let question, let words):
      guard state.chatAnswer.mayChoose else { return .none }
      state.chatAnswer.card?.say(words, in: question)
      return .send(.typing(.used))
    case .sendTapped:
      return send(&state)
    case .sendAgainTapped(let id):
      return sendAgain(id, &state)
    case .putAwayTapped:
      guard state.chatAnswer.card?.isLive == false else { return .none }
      state.chatAnswer.putAway()
      return .cancel(id: CancelID.settling)
    }
  }

  /// The settling time counts only while the card is on the screen with nothing over it. SwiftUI may build its view
  /// anew, so only the view that showed it last can say that it is hidden (formal/ios-chat-answer/Sight.tla).
  private func watch(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .cardShown(let id, let view):
      guard state.chatAnswer.card?.request.id == id else { return .none }
      state.chatAnswer.card?.seen(in: view)
      return .run { [clock] send in
        try await clock.sleep(for: Self.settling)
        await send(.chatAnswer(.cardSettled(id)))
      }
      .cancellable(id: CancelID.settling, cancelInFlight: true)
    case .cardHidden(let id, let view):
      guard let card = state.chatAnswer.card, card.request.id == id, card.view == view else { return .none }
      state.chatAnswer.card?.seen(in: nil)
      return .cancel(id: CancelID.settling)
    case .cardSettled(let id):
      if state.chatAnswer.card?.request.id == id { state.chatAnswer.card?.isSettled = true }
      return .none
    default:
      return .none
    }
  }

  private func end(_ channel: Int, isFinal: Bool, _ state: inout State) -> Effect<Action> {
    guard let open = state.chatAnswer.channel, open.number == channel else { return .none }
    state.chatAnswer.channel = nil
    let snapshots = state.macs[id: open.place.tab.mac]?.snapshotsAnswered ?? 0
    state.chatAnswer.ended = ChatAnswerState.Ended(place: open.place, snapshots: snapshots, isFinal: isFinal)
    return .cancel(id: CancelID.channel)
  }

  /// The request and the choices are those of the card at the tap, never looked up again.
  private func send(_ state: inout State) -> Effect<Action> {
    guard let card = state.chatAnswer.card, state.chatAnswer.mayAnswer(card) else { return .none }
    let answer = ClaudeRequestAnswer(request: card.request.id, tap: uuid(), choices: card.picks)
    let tap = ChatAnswerState.Tap(answer: answer, mac: card.tab.mac, session: card.session)
    state.chatAnswer.taps.append(tap)
    return .send(.typing(.run(tap.action)))
  }

  private func sendAgain(_ id: UUID, _ state: inout State) -> Effect<Action> {
    guard let index = state.chatAnswer.taps.firstIndex(where: { $0.id == id }),
      state.chatAnswer.taps[index].says == .unknown, let card = state.chatAnswer.card, card.isLive, card.isSettled,
      card.request.id == state.chatAnswer.taps[index].answer.request
    else { return .none }
    state.chatAnswer.taps[index].says = .sending
    state.chatAnswer.taps[index].tries += 1
    return .send(.typing(.run(state.chatAnswer.taps[index].action)))
  }

  /// Only the answer about a tap that is on its way counts.
  private func hear(
    _ result: Result<KageSSHOutput, any Error>, about id: UUID, _ state: inout State
  ) -> Effect<Action> {
    guard let index = state.chatAnswer.taps.firstIndex(where: { $0.id == id }),
      state.chatAnswer.taps[index].says == .sending
    else { return .none }
    state.chatAnswer.taps[index].says = ChatAnswerState.Says(result, tries: state.chatAnswer.taps[index].tries)
    return .none
  }

  /// One channel, for the chat on screen while its Mac's connection is open. A card of another chat goes.
  private func follow(_ state: inout State) -> Effect<Action> {
    let shown = state.chatOnScreen
    var leaving: Effect<Action> = .none
    if let card = state.chatAnswer.card, card.tab != shown {
      state.chatAnswer.card = nil
      leaving = .cancel(id: CancelID.settling)
    }
    if state.chatAnswer.listed?.tab != shown { state.chatAnswer.listed = nil }
    let wanted = state.wantedRequests
    guard wanted != state.chatAnswer.channel?.place else { return leaving }
    state.chatAnswer.channel = nil
    let snapshots = wanted.flatMap { state.macs[id: $0.tab.mac]?.snapshotsAnswered } ?? 0
    guard let wanted, let link = state.macs[id: wanted.tab.mac]?.link?.link,
      state.chatAnswer.mayOpen(wanted, snapshots: snapshots)
    else { return .merge(leaving, .cancel(id: CancelID.channel)) }
    state.chatAnswer.channelsOpened += 1
    let number = state.chatAnswer.channelsOpened
    state.chatAnswer.channel = ChatAnswerState.Channel(number: number, place: wanted)
    state.chatAnswer.ended = nil
    let opening: Effect<Action> = .run { send in
      for try await list in link.requests(wanted.session) {
        await send(.chatAnswer(.listed(ChatAnswerAction.Listed(channel: number, list: list))))
      }
      await send(.chatAnswer(.channelEnded(channel: number, isFinal: false)))
    } catch: { error, send in
      await send(.chatAnswer(.channelEnded(channel: number, isFinal: ChatAnswerState.isFinal(error))))
    }
    return .merge(leaving, opening.cancellable(id: CancelID.channel, cancelInFlight: true))
  }

  private func forget(_ mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    state.chatAnswer.taps.removeAll { $0.mac == mac }
    return .none
  }
}

extension ChatAnswerState {
  /// A list is always the whole list: a card it doesn't hold is closed, and keeps its place.
  mutating func take(_ list: ClaudeRequestList, on place: Place) {
    listed = Listed(tab: place.tab, session: place.session, list: list)
    guard let card else {
      self.card = list.requests.first.map { draw($0, tab: place.tab, session: place.session) }
      return
    }
    if card.isLive, !list.requests.contains(where: { $0.id == card.request.id }) { self.card?.isLive = false }
  }

  /// The next card appears only now, where the closed one was.
  mutating func putAway() {
    card = listed.flatMap { listed in
      listed.list.requests.first.map { draw($0, tab: listed.tab, session: listed.session) }
    }
  }

  /// A card drawn again while a tap on its request may still count shows that tap's choices.
  private func draw(_ request: ClaudeRequest, tab: ProjectsFeature.OpenTab, session: String) -> Card {
    var card = Card(tab: tab, session: session, request: request)
    if let tap = tap(on: request.id), !tap.says.allowsAnotherTap, tap.answer.choices.count == card.picks.count {
      card.picks = tap.answer.choices
    }
    return card
  }

  /// The picks change only while the card is live and no tap on it may still count, so Send Again sends what is shown.
  var mayChoose: Bool {
    guard let card, card.isLive else { return false }
    return tap(on: card.request.id).map(\.says.allowsAnotherTap) != false
  }

  func mayOpen(_ place: Place, snapshots: Int) -> Bool {
    guard let ended, ended.place == place else { return true }
    return !ended.isFinal && snapshots > ended.snapshots
  }

  static func isFinal(_ error: any Error) -> Bool {
    if case SessionWatchProblem.refused(_, DeviceGateRefusal.unknownAction.message) = error { return true }
    return false
  }
}

extension ChatAnswerState.Card {
  mutating func pick(_ label: String, in question: Int) {
    guard request.questions.indices.contains(question),
      request.questions[question].options.contains(where: { $0.label == label })
    else { return }
    if request.questions[question].allowsSeveral {
      if let index = picks[question].labels.firstIndex(of: label) {
        picks[question].labels.remove(at: index)
      } else {
        picks[question].labels.append(label)
      }
    } else {
      picks[question] = ClaudeChoice(labels: [label])
    }
  }

  mutating func say(_ words: String, in question: Int) {
    guard request.questions.indices.contains(question) else { return }
    picks[question].own = words.isEmpty ? nil : words
    if !words.isEmpty, !request.questions[question].allowsSeveral { picks[question].labels = [] }
  }
}

extension ChatAnswerState.Tap {
  var action: TypingAction {
    TypingAction(id: id, mac: mac, request: .answer(session: session), answer: answer)
  }
}

extension ProjectsFeature.State {
  /// The tab whose chat is on screen.
  fileprivate var chatOnScreen: ProjectsFeature.OpenTab? {
    guard let openTab, macs[id: openTab.mac]?.chat.surroundings.place?.tab == openTab.tab else { return nil }
    return openTab
  }

  fileprivate var wantedRequests: ChatAnswerState.Place? {
    guard let tab = chatOnScreen, let mac = macs[id: tab.mac], let session = mac.chat.surroundings.place?.session,
      let link = mac.link
    else { return nil }
    return ChatAnswerState.Place(tab: tab, session: session, link: link.generation)
  }
}
