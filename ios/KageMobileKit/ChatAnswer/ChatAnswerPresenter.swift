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
      noteLatestPlan(&state)
      return .merge(answering, follow(&state))
    }
  }

  private func noteLatestPlan(_ state: inout State) {
    if let card = state.chatAnswer.card, card.isLive, card.request.plan != nil {
      state.chatAnswer.latestPlans[card.tab] = ChatAnswerState.LatestPlan(request: card.request.id)
    }
    guard let listed = state.chatAnswer.listed, let latest = state.chatAnswer.latestPlans[listed.tab],
      latest.closedAfterSnapshot == nil, !listed.list.requests.contains(where: { $0.id == latest.request })
    else { return }
    let asked = state.macs[id: listed.tab.mac]?.snapshotsAsked
    state.chatAnswer.latestPlans[listed.tab]?.closedAfterSnapshot = asked
  }

  private func take(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .listed(let listed):
      guard let channel = state.chatAnswer.channel, channel.number == listed.channel else { return .none }
      return state.chatAnswer.take(listed.list, on: channel.place) ? settleBothAnew(&state) : .none
    case .channelEnded(let channel, let isFinal):
      return end(channel, isFinal: isFinal, &state)
    case .cardShown, .cardHidden, .cardSettled:
      return watch(action, &state)
    case .buttonShown, .buttonHidden, .buttonSettled:
      return watchButton(action, &state)
    case .optionTapped, .ownWordsChanged, .refusalWordsChanged:
      return choose(action, &state)
    case .sendTapped:
      return send(&state)
    case .allowTapped:
      return decide(.allow, &state)
    case .denyTapped:
      return state.chatAnswer.card.map { decide($0.refusal, &state) } ?? .none
    case .approveTapped(let approval):
      return approve(with: approval.mode, &state)
    case .sendAgainTapped(let id):
      return sendAgain(id, &state)
    case .putAwayTapped:
      guard state.chatAnswer.card?.isLive == false else { return .none }
      state.chatAnswer.putAway()
      return .none
    }
  }

  private func choose(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    guard state.chatAnswer.mayChoose else { return .none }
    switch action {
    case .optionTapped(let question, let label):
      state.chatAnswer.card?.pick(label, in: question)
    case .ownWordsChanged(let question, let words):
      state.chatAnswer.card?.say(words, in: question)
    case .refusalWordsChanged(let words):
      return write(words, &state)
    default:
      return .none
    }
    return .send(.typing(.used))
  }

  /// Without words Allow Once turns on again, while a finger may be on its way to where it was off.
  private func write(_ words: String, _ state: inout State) -> Effect<Action> {
    guard let card = state.chatAnswer.card, card.request.isDecided else { return .none }
    state.chatAnswer.card?.refusalWords = words
    let used = Effect<Action>.send(.typing(.used))
    guard card.hasRefusalWords, state.chatAnswer.card?.hasRefusalWords == false, let button = card.button else {
      return used
    }
    state.chatAnswer.card?.sawButton(in: button)
    return .merge(used, settle(.lastButton, &state))
  }

  /// The settling time counts only while the card is on the screen with nothing over it. SwiftUI may build its view
  /// anew, so only the view that showed it last can say that it is hidden (formal/ios-chat-answer/Sight.tla).
  private func watch(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .cardShown(let id, let view):
      guard state.chatAnswer.card?.request.id == id else { return .none }
      state.chatAnswer.card?.seen(in: view)
      return settle(.card, &state)
    case .cardHidden(let id, let view):
      guard let card = state.chatAnswer.card, card.request.id == id, card.view == view else { return .none }
      state.chatAnswer.card?.seen(in: nil)
      state.chatAnswer.times.stop(.card)
      return .none
    case .cardSettled(let time):
      if state.chatAnswer.times.isLatest(time, of: .card) { state.chatAnswer.card?.isSettled = true }
      return .none
    default:
      return .none
    }
  }

  /// The same for the button below a command's or a change's last line, whose view goes and comes with the scrolling.
  private func watchButton(_ action: ChatAnswerAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .buttonShown(let id, let view):
      guard state.chatAnswer.card?.request.id == id else { return .none }
      state.chatAnswer.card?.sawButton(in: view)
      return settle(.lastButton, &state)
    case .buttonHidden(let id, let view):
      guard let card = state.chatAnswer.card, card.request.id == id, card.button == view else { return .none }
      state.chatAnswer.card?.sawButton(in: nil)
      state.chatAnswer.times.stop(.lastButton)
      return .none
    case .buttonSettled(let time):
      if state.chatAnswer.times.isLatest(time, of: .lastButton) { state.chatAnswer.card?.isButtonSettled = true }
      return .none
    default:
      return .none
    }
  }

  /// TCA cancels an effect only once the next one's task runs, which may be after the old end was heard, and of two
  /// that begin together either may cancel the other. So every time runs out, and its number says whether it counts.
  private func settle(_ part: ChatAnswerState.Times.Part, _ state: inout State) -> Effect<Action> {
    let time = state.chatAnswer.times.begin(part)
    return .run { [clock] send in
      try await clock.sleep(for: Self.settling)
      await send(.chatAnswer(part == .card ? .cardSettled(time: time) : .buttonSettled(time: time)))
    }
  }

  /// A reply puts other buttons where those of a decision were, while a finger may be on its way to one of the old.
  private func settleAnew(after id: UUID, _ state: inout State) -> Effect<Action> {
    guard let tap = state.chatAnswer.taps.first(where: { $0.id == id }), tap.says.isDone,
      let card = state.chatAnswer.card, card.request.isDecided, card.request.id == tap.answer.request
    else { return .none }
    return settleBothAnew(&state)
  }

  private func settleBothAnew(_ state: inout State) -> Effect<Action> {
    guard let card = state.chatAnswer.card else { return .none }
    state.chatAnswer.card?.settlesAnew()
    return .merge(
      card.view == nil ? .none : settle(.card, &state),
      card.button == nil ? .none : settle(.lastButton, &state))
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
    return goOut(ClaudeRequestAnswer(request: card.request.id, tap: uuid(), choices: card.picks), from: card, &state)
  }

  private func decide(_ decision: ClaudeDecision, _ state: inout State) -> Effect<Action> {
    guard let card = state.chatAnswer.card, state.chatAnswer.mayDecide(decision, on: card) else { return .none }
    return goOut(ClaudeRequestAnswer(request: card.request.id, tap: uuid(), decision: decision), from: card, &state)
  }

  private func approve(with mode: ClaudeModeAfterPlan, _ state: inout State) -> Effect<Action> {
    guard let card = state.chatAnswer.card, state.chatAnswer.mayApprove(with: mode, card) else { return .none }
    return goOut(ClaudeRequestAnswer(request: card.request.id, tap: uuid(), approvingWith: mode), from: card, &state)
  }

  private func goOut(
    _ answer: ClaudeRequestAnswer, from card: ChatAnswerState.Card, _ state: inout State
  ) -> Effect<Action> {
    let tap = ChatAnswerState.Tap(answer: answer, mac: card.tab.mac, session: card.session)
    state.chatAnswer.taps.append(tap)
    return .send(.typing(.run(tap.action)))
  }

  private func sendAgain(_ id: UUID, _ state: inout State) -> Effect<Action> {
    guard let index = state.chatAnswer.taps.firstIndex(where: { $0.id == id }),
      state.chatAnswer.taps[index].says == .unknown, let card = state.chatAnswer.card, card.isLive,
      card.takes(state.chatAnswer.taps[index]), card.request.id == state.chatAnswer.taps[index].answer.request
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
    if state.chatAnswer.taps[index].says == .sent {
      state.chatAnswer.dropKeptWords(for: state.chatAnswer.taps[index].answer.request)
    }
    return settleAnew(after: id, &state)
  }

  /// One channel, for the chat on screen while its Mac's connection is open. A card of another chat goes, and of a
  /// plan's the words that weren't sent are kept.
  private func follow(_ state: inout State) -> Effect<Action> {
    let shown = state.chatOnScreen
    if let card = state.chatAnswer.card, card.tab != shown { state.chatAnswer.leave(card) }
    if state.chatAnswer.listed?.tab != shown { state.chatAnswer.listed = nil }
    let wanted = state.wantedRequests
    guard wanted != state.chatAnswer.channel?.place else { return .none }
    state.chatAnswer.channel = nil
    let snapshots = wanted.flatMap { state.macs[id: $0.tab.mac]?.snapshotsAnswered } ?? 0
    guard let wanted, let link = state.macs[id: wanted.tab.mac]?.link?.link,
      state.chatAnswer.mayOpen(wanted, snapshots: snapshots)
    else { return .cancel(id: CancelID.channel) }
    state.chatAnswer.channelsOpened += 1
    let number = state.chatAnswer.channelsOpened
    state.chatAnswer.channel = ChatAnswerState.Channel(number: number, place: wanted)
    state.chatAnswer.ended = nil
    let opening: Effect<Action> = .run { send in
      let lists = link.requests(
        wanted.session, wanted.listsCommands, wanted.listsChanges, wanted.tellsReasons, wanted.listsPlans,
        wanted.listsApprovals)
      for try await list in lists {
        await send(.chatAnswer(.listed(ChatAnswerAction.Listed(channel: number, list: list))))
      }
      await send(.chatAnswer(.channelEnded(channel: number, isFinal: false)))
    } catch: { error, send in
      await send(.chatAnswer(.channelEnded(channel: number, isFinal: ChatAnswerState.isFinal(error))))
    }
    return opening.cancellable(id: CancelID.channel, cancelInFlight: true)
  }

  private func forget(_ mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    state.chatAnswer.taps.removeAll { $0.mac == mac }
    state.chatAnswer.kept.removeAll { $0.tab.mac == mac }
    state.chatAnswer.latestPlans = state.chatAnswer.latestPlans.filter { $0.key.mac != mac }
    guard state.chatAnswer.card?.tab.mac == mac else { return .none }
    state.chatAnswer.dropCardWithItsTimes()
    return .none
  }
}

extension ChatAnswerState {
  /// A list is always the whole list: a card it doesn't hold is closed, and keeps its place. True when a plan's card
  /// now says something else about approving it.
  mutating func take(_ list: ClaudeRequestList, on place: Place) -> Bool {
    let list = place.listsApprovals ? list : list.withoutApprovals
    let listed = Listed(tab: place.tab, session: place.session, list: list)
    self.listed = listed
    guard let card else {
      self.card = next(in: listed)
      return false
    }
    guard card.isLive else { return false }
    guard let request = list.requests.first(where: { $0.id == card.request.id }) else {
      self.card?.isLive = false
      return false
    }
    guard let plan = request.plan, plan.approval != card.request.plan?.approval else { return false }
    self.card?.follow(plan.approval)
    return true
  }

  /// The next card appears only now, where the closed one was.
  mutating func putAway() {
    dropCardWithItsTimes()
    card = listed.flatMap { next(in: $0) }
  }

  mutating func dropCardWithItsTimes() {
    card = nil
    times.stopAll()
  }

  /// The card goes with its chat.
  mutating func leave(_ card: Card) {
    dropCardWithItsTimes()
    guard card.request.plan != nil, card.hasRefusalWords, tap(on: card.request.id)?.says != .sent else { return }
    kept.append(card)
  }

  mutating func dropKeptWords(for request: UUID) { kept.removeAll { $0.request.id == request } }

  /// A plan that closed while its chat wasn't on screen comes first, closed, with its words.
  private mutating func next(in listed: Listed) -> Card? {
    let open = listed.list.requests
    if let index = kept.firstIndex(where: { card in
      card.tab == listed.tab && !open.contains { $0.id == card.request.id }
    }) {
      var card = kept.remove(at: index)
      card.seen(in: nil)
      card.sawButton(in: nil)
      card.isLive = false
      return card
    }
    guard let request = open.first else { return nil }
    var card = draw(request, tab: listed.tab, session: listed.session)
    if let index = kept.firstIndex(where: { $0.request.id == request.id }) {
      card.refusalWords = kept.remove(at: index).refusalWords
    }
    return card
  }

  /// A card drawn again while a tap on its request may still count shows that tap's choices.
  private func draw(_ request: ClaudeRequest, tab: ProjectsFeature.OpenTab, session: String) -> Card {
    var card = Card(tab: tab, session: session, request: request)
    guard let tap = tap(on: request.id), !tap.says.allowsAnotherTap else { return card }
    switch tap.answer.content {
    case .choices(let choices) where choices.count == card.picks.count: card.picks = choices
    case .decision(.deny(let words)): card.refusalWords = words ?? ""
    default: break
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
    return ChatAnswerState.Place(
      tab: tab, session: session, link: link.generation, listsCommands: mac.snapshot?.listsClaudesCommands == true,
      listsChanges: mac.snapshot?.listsClaudesChanges == true,
      tellsReasons: mac.snapshot?.tellsClaudesReasons == true,
      listsPlans: mac.snapshot?.mayBeAskedForPlans == true,
      listsApprovals: mac.snapshot?.mayBeAskedForPlans == true && mac.snapshot?.listsPlanApprovals == true)
  }
}

extension MacSnapshot {
  /// Whoever asks for plans says every word before it too.
  var mayBeAskedForPlans: Bool {
    listsClaudesCommands == true && listsClaudesChanges == true && tellsClaudesReasons == true
      && listsClaudesPlans == true
  }
}
