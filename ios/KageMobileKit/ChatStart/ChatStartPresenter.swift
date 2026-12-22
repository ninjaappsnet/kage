import ComposableArchitecture
import Foundation

/// Starts Claude in a folder of a Mac and hands the first message to the chat of the tab the Mac opens, modelled in
/// formal/ios-chat-start/Start.tla.
struct ChatStartPresenter: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action
  typealias OpenTab = ProjectsFeature.OpenTab

  static let patience: Duration = .seconds(60)

  enum CancelID: Hashable { case patience(MacWorktree) }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .chatStart(let action):
        return take(action, &state)

      case .typing(.delegate(.actionAnswered(let id, let result))):
        return hear(result, about: id, &state)

      case .macs(.element(let mac, .snapshotAnswered(let generation, .success(.snapshot(let snapshot))))):
        guard let connection = state.macs[id: mac], connection.phase == .connected, connection.generation == generation
        else { return .none }
        return .merge(state.chatStart.starts.keys.filter { $0.mac == mac }.map { read(snapshot, about: $0, &state) })

      case .forgetFinished(let mac, .success):
        return forget(mac, &state)

      default:
        return .none
      }
    }
  }

  private func take(_ action: ChatStartAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .newTapped(let place):
      return begin(in: place, &state)

    case .shownChanged(let place):
      if place == nil, let shown = state.chatStart.shown { leaveBox(of: shown, &state) }
      state.chatStart.shown = place
      return .none

    case .textChanged(let place, let text):
      guard state.chatStart.starts[place]?.phase == .writing else { return .none }
      state.chatStart.starts[place]?.text = text
      state.chatStart.starts[place]?.notice = nil
      return .send(.typing(.used))

    case .accountPicked(let place, let account):
      guard state.chatStart.starts[place]?.mayPickAccount == true else { return .none }
      state.chatStart.starts[place]?.account = account
      return .none

    case .sendTapped(let place):
      return askForTab(in: place, &state)

    case .coverChanged(let tab, let isCovered):
      guard tab == state.openTab else { return .none }
      state.chatStart.look = ChatStartState.Look(tab: tab, isCovered: isCovered)
      return .none

    case .patienceOver(let place, let tab):
      guard let start = state.chatStart.starts[place], start.tab == tab, start.isWaiting else { return .none }
      state.chatStart.starts[place]?.phase = .resting
      let shown = OpenTab(place, tab)
      state.chatSend.notices[shown] = .outOfPatience(state.chatOnScreen(of: shown)?.start)
      return .none
    }
  }

  private func begin(in place: MacWorktree, _ state: inout State) -> Effect<Action> {
    guard let mac = state.macs[id: place.mac], !mac.isForgotten else { return .none }
    if let start = state.chatStart.starts[place], start.isKnown, let tab = start.tab {
      return show(OpenTab(place, tab), &state)
    }
    guard let folder = state.reported(place) else {
      return report("This worktree isn't on \(mac.shownName) any more.", &state)
    }
    guard folder.newTabClaudeAccountID != nil else {
      return report("Update Kage on \(mac.shownName) to start a conversation from this device.", &state)
    }
    if state.chatStart.starts[place] == nil { state.chatStart.starts[place] = ChatStartState.Start() }
    state.chatStart.shown = place
    return .none
  }

  /// Nobody waits any more for the tab the Mac was asked for.
  private func leaveBox(of place: MacWorktree, _ state: inout State) {
    guard state.chatStart.starts[place]?.isOpening == true else { return }
    let mac = state.name(of: place.mac)
    state.chatStart.starts[place]?.phase = .writing
    state.chatStart.starts[place]?.notice = .mayBeOpen(on: mac)
  }

  private func askForTab(in place: MacWorktree, _ state: inout State) -> Effect<Action> {
    guard state.chatStart.shown == place, let start = state.chatStart.starts[place], start.phase == .writing,
      let mac = state.macs[id: place.mac], !mac.isForgotten, mac.phase == .connected
    else { return .none }
    let obstacle = DeviceSayText(start.text).obstacle
    guard obstacle != .empty else { return .none }
    if let obstacle {
      state.chatStart.starts[place]?.notice = ChatSendState.Notice(text: obstacle.notice.text)
      return .none
    }
    let accounts = mac.snapshot?.claudeAccounts
    guard let account = state.account(for: place), accounts?.contains(where: { $0.id == account }) != false else {
      state.chatStart.starts[place]?.account = nil
      state.chatStart.starts[place]?.notice = .nothingSent("That Claude account isn't on \(mac.shownName) any more.")
      return .none
    }
    let tab = start.tab ?? uuid()
    let ask = uuid()
    state.chatStart.starts[place]?.tab = tab
    state.chatStart.starts[place]?.asks.insert(ask)
    state.chatStart.starts[place]?.phase = .opening(ask)
    state.chatStart.starts[place]?.notice = nil
    let request = DeviceGateRequest.startClaude(worktreeID: place.worktree, tabID: tab, accountID: account)
    return .send(.typing(.run(TypingAction(id: ask, mac: place.mac, request: request))))
  }

  /// What an answer says about the tab always counts. Only the one the person waits for moves the start.
  private func hear(
    _ result: Result<KageSSHOutput, any Error>, about ask: TypingAction.ID, _ state: inout State
  ) -> Effect<Action> {
    guard let (place, start) = state.chatStart.starts.first(where: { $0.value.asks.contains(ask) }),
      let tab = start.tab
    else { return .none }
    state.chatStart.starts[place]?.asks.remove(ask)
    let name = state.name(of: place.mac)
    let isAwaited = start.phase == .opening(ask)
    switch ChatStartAnswer(result, on: name, lockedBecause: state.typing.problem) {
    case .open:
      learn(of: tab, in: place, &state)
      if isAwaited, state.isLookingAtBox(of: place) { return wait(for: tab, in: place, &state) }
      return isAwaited || start.phase == .writing ? handOver(to: tab, in: place, &state) : .none
    case .closed:
      return isAwaited || start.phase == .writing ? letGo(of: tab, in: place, &state) : .none
    case .notOpened(let notice):
      return isAwaited ? goBack(in: place, saying: notice, &state) : .none
    case .unknown:
      state.chatStart.starts[place]?.mayBeThere = true
      return isAwaited ? goBack(in: place, saying: .mayBeOpen(on: name), &state) : .none
    }
  }

  private func learn(of tab: UUID, in place: MacWorktree, _ state: inout State) {
    guard state.chatStart.starts[place]?.isKnown == false else { return }
    let asked = state.macs[id: place.mac]?.snapshotsAsked ?? 0
    state.chatStart.starts[place]?.knownAfterSnapshot = asked
    let isListed = state.macs[id: place.mac]?.snapshot?.tab(tab.uuidString) != nil
    state.macs[id: place.mac]?.startedChats[tab.uuidString] = StartedChat(wasListed: isListed)
  }

  private func goBack(
    in place: MacWorktree, saying notice: ChatSendState.Notice, _ state: inout State
  ) -> Effect<Action> {
    if let start = state.chatStart.starts[place], start.isKnown, let tab = start.tab {
      return handOver(to: tab, in: place, &state)
    }
    state.chatStart.starts[place]?.phase = .writing
    state.chatStart.starts[place]?.notice = notice
    return .none
  }

  /// The text is the tab's draft from here on, and goes out once Claude is ready.
  private func wait(for tab: UUID, in place: MacWorktree, _ state: inout State) -> Effect<Action> {
    let wait = ChatStartState.Wait(turn: state.typing.turn, text: moveText(to: tab, in: place, &state))
    state.chatStart.starts[place]?.phase = .waiting(wait)
    let patience = Effect<Action>.run { [clock] send in
      try await clock.sleep(for: Self.patience)
      await send(.chatStart(.patienceOver(place, tab: tab)))
    }
    return .merge(
      show(OpenTab(place, tab), &state), patience.cancellable(id: CancelID.patience(place), cancelInFlight: true))
  }

  /// The tab is there, but nobody waited for it: its draft goes out with a tap only.
  private func handOver(to tab: UUID, in place: MacWorktree, _ state: inout State) -> Effect<Action> {
    let text = moveText(to: tab, in: place, &state)
    state.chatStart.starts[place]?.phase = .resting
    if !text.isEmpty { state.chatSend.notices[OpenTab(place, tab)] = .sendIt }
    return state.chatStart.shown == place ? show(OpenTab(place, tab), &state) : .none
  }

  private func moveText(to tab: UUID, in place: MacWorktree, _ state: inout State) -> String {
    let text = state.chatStart.starts[place]?.text ?? ""
    state.drafts[OpenTab(place, tab)] = text.isEmpty ? nil : text
    state.chatStart.starts[place]?.text = ""
    state.chatStart.starts[place]?.notice = nil
    return text
  }

  private func show(_ tab: OpenTab, _ state: inout State) -> Effect<Action> {
    state.chatStart.shown = nil
    guard state.macs[id: tab.mac]?.viewed != .tab(tab.tab) else {
      return .send(.macs(.element(id: tab.mac, action: .faceChosen(.chat))))
    }
    state.macs[id: tab.mac]?.chosenFaces[tab.tab] = .chat
    return .send(.tabOpened(tab))
  }

  /// A snapshot that lists the tab says that it is there. One without it says that it is closed only when it was asked
  /// for after the app knew of the tab: until then the Mac may still open it.
  private func read(_ snapshot: MacSnapshot, about place: MacWorktree, _ state: inout State) -> Effect<Action> {
    guard let start = state.chatStart.starts[place], let tab = start.tab else { return .none }
    if snapshot.tab(tab.uuidString) != nil {
      learn(of: tab, in: place, &state)
      return start.phase == .writing ? handOver(to: tab, in: place, &state) : .none
    }
    guard let known = start.knownAfterSnapshot, let asked = state.macs[id: place.mac]?.snapshotsAsked, asked > known,
      !start.isOpening, !state.chatSend.isSending(in: OpenTab(place, tab))
    else { return .none }
    return letGo(of: tab, in: place, &state)
  }

  /// The tab was closed at the Mac. What was written for it goes back to the folder's box, and the next Send opens
  /// another one.
  private func letGo(of tab: UUID, in place: MacWorktree, _ state: inout State) -> Effect<Action> {
    let closed = OpenTab(place, tab)
    let text = state.drafts[closed] ?? state.chatStart.starts[place]?.text ?? ""
    let wasOnScreen = state.openTab == closed
    state.drafts[closed] = nil
    state.chatSend.notices[closed] = nil
    state.macs[id: place.mac]?.startedChats[closed.tab] = nil
    let account = state.chatStart.starts[place]?.account
    let ending = Effect<Action>.cancel(id: CancelID.patience(place))
    guard !text.allSatisfy(\.isWhitespace) else {
      state.chatStart.starts[place] = nil
      if state.chatStart.shown == place { state.chatStart.shown = nil }
      return ending
    }
    state.chatStart.starts[place] = ChatStartState.Start(
      text: text, account: account, notice: .tabClosed(on: state.name(of: place.mac)))
    guard wasOnScreen else { return ending }
    state.chatStart.shown = place
    return .merge(ending, .send(.tabOpened(nil)))
  }

  private func forget(_ mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    let gone = state.chatStart.starts.keys.filter { $0.mac == mac }
    for place in gone { state.chatStart.starts[place] = nil }
    if state.chatStart.shown?.mac == mac { state.chatStart.shown = nil }
    return .merge(gone.map { .cancel(id: CancelID.patience($0)) })
  }

  private func report(_ reason: String, _ state: inout State) -> Effect<Action> {
    guard state.isOnScreen else { return .none }
    state.report(
      AlertState {
        TextState("Couldn't Start a Conversation")
      } actions: {
        ButtonState(role: .cancel) { TextState("OK") }
      } message: {
        TextState(reason)
      })
    return .none
  }
}

extension ProjectsFeature.OpenTab {
  init(_ place: MacWorktree, _ tab: UUID) { self.init(mac: place.mac, tab: tab.uuidString) }
}

extension ProjectsFeature.State {
  /// The chat of this tab, while it is on screen.
  func chatOnScreen(of tab: ProjectsFeature.OpenTab) -> ChatFeature.State? {
    guard openTab == tab, let chat = macs[id: tab.mac]?.chat, chat.surroundings.place?.tab == tab.tab else {
      return nil
    }
    return chat
  }

  fileprivate func isLookingAtBox(of place: MacWorktree) -> Bool {
    chatStart.shown == place && isOnScreen && isAllowed && typing.lock == .unlocked
  }

  fileprivate func name(of mac: PairedMac.ID) -> String { macs[id: mac]?.shownName ?? "this Mac" }
}
