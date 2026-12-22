import ComposableArchitecture
import Foundation

/// Sends what is written in a chat over the typing connection and follows it until the conversation shows it, modelled
/// in formal/ios-chat-send/Send.tla.
struct ChatSendPresenter: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action

  static let patience: Duration = .seconds(30)

  private enum CancelID: Hashable { case patience(SentMessage.ID) }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .chatSend(.sendTapped(let tab, let file)):
        guard state.takesSend(over: file, in: tab) else { return .none }
        return send(state.drafts[tab] ?? "", in: tab, over: file, &state)

      case .chatSend(.sendAgainTapped(let id, let file)):
        guard let message = state.chatSend.message(id), message.phase.isOver,
          state.takesSend(over: file, in: message.tab)
        else { return .none }
        return send(message.text, in: message.tab, over: file, insteadOf: id, &state)

      case .chatSend(.removeTapped(let id)):
        guard state.chatSend.message(id)?.phase.isOver == true else { return .none }
        return end(id, &state)

      case .chatSend(.patienceOver(let id)):
        return giveUp(on: id, &state)

      case .draftChanged(let tab, _):
        state.chatSend.notices[tab] = nil
        state.named?.saysSent = false
        return .none

      case .typing(.delegate(.actionAnswered(let id, let result))):
        return hear(result, about: id, &state)

      case .macs(.element(let mac, _)):
        return follow(mac, &state)

      case .forgetFinished(let mac, .success):
        return forget(mac, &state)

      default:
        return .none
      }
    }
  }

  /// With a turn it goes out without a tap, only while typing stays unlocked since that turn.
  func send(
    _ text: String, in tab: ProjectsFeature.OpenTab, over file: FilesFeature.NamedFile? = nil,
    insteadOf old: SentMessage.ID? = nil, turn: Int? = nil, _ state: inout State
  ) -> Effect<Action> {
    guard state.canSendMessage(in: tab), let mac = state.macs[id: tab.mac], let rows = mac.shownRows(of: tab.tab) else {
      return .none
    }
    let obstacle = DeviceSayText(text).obstacle
    guard obstacle != .empty else { return .none }
    guard obstacle == nil, let session = mac.sayingSession(of: tab.tab) else {
      state.chatSend.notices[tab] = (obstacle ?? .notRunning).notice
      return .none
    }
    if let file, let obstacle = state.sayObstacle(over: file) {
      state.chatSend.notices[tab] = ChatSendState.Notice(text: obstacle)
      return .none
    }
    let message = SentMessage(
      id: uuid(), tab: tab, conversation: file?.file.conversation ?? rows.conversation, over: file, text: text,
      after: rows.upTo)
    let replacing = old.map { end($0, &state) } ?? .none
    if old == nil { state.drafts[tab] = nil }
    state.chatSend.notices[tab] = nil
    state.named?.saysSent = false
    state.chatSend.messages.append(message)
    let action = TypingAction(
      id: message.id, mac: tab.mac, request: .say(session: session),
      message: DeviceSayMessage(id: message.id, conversation: message.conversation, text: text), turn: turn)
    return .concatenate(replacing, .send(.typing(.run(action))))
  }

  /// Only the first answer about a message that is still on its way counts.
  private func hear(
    _ result: Result<KageSSHOutput, any Error>, about id: SentMessage.ID, _ state: inout State
  ) -> Effect<Action> {
    guard let message = state.chatSend.message(id), message.phase == .sending else { return .none }
    let mac = state.macs[id: message.tab.mac]?.shownName ?? "this Mac"
    switch SayAnswer(result, on: mac, lockedBecause: state.typing.problem) {
    case .typedAndReturned:
      state.chatSend.change(id, to: .returned)
      return .merge(waitForRow(id), follow(message.tab.mac, &state))
    case .stands(let obstacle):
      state.chatSend.change(id, to: .stands(obstacle))
      return .none
    case .unknown:
      state.chatSend.change(id, to: .unknown(.cutOff))
      return .none
    case .notSent(let notice):
      let written = state.drafts[message.tab]
      state.drafts[message.tab] = [message.text, written].compactMap(\.self).joined(separator: "\n")
      state.chatSend.notices[message.tab] = message.over == nil ? notice : notice.overAFile
      return end(id, &state)
    }
  }

  private func waitForRow(_ id: SentMessage.ID) -> Effect<Action> {
    .run { [clock] send in
      try await clock.sleep(for: Self.patience)
      await send(.chatSend(.patienceOver(id)))
    }
    .cancellable(id: CancelID.patience(id), cancelInFlight: true)
  }

  /// Nothing is missing while the chat isn't on screen, or while Claude works: it comes to the message later.
  private func giveUp(on id: SentMessage.ID, _ state: inout State) -> Effect<Action> {
    guard let message = state.chatSend.message(id), message.phase == .returned else { return .none }
    if let mac = state.macs[id: message.tab.mac], let tab = mac.snapshot?.tab(message.tab.tab),
      !mac.isFollowing(tab.id) || tab.isClaudeWorking
    {
      return waitForRow(id)
    }
    state.chatSend.change(id, to: .unknown(.notShown))
    return .none
  }

  private func follow(_ mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    guard let chat = state.macs[id: mac]?.chat, let tab = chat.surroundings.place?.tab, let rows = chat.rows else {
      return .none
    }
    let over = state.chatSend.follow(rows, in: ProjectsFeature.OpenTab(mac: mac, tab: tab))
    if !over.isEmpty, state.named?.tab == ProjectsFeature.OpenTab(mac: mac, tab: tab) { state.named?.saysSent = true }
    return .merge(over.map { .cancel(id: CancelID.patience($0)) })
  }

  private func end(_ id: SentMessage.ID, _ state: inout State) -> Effect<Action> {
    state.chatSend.messages.removeAll { $0.id == id }
    return .cancel(id: CancelID.patience(id))
  }

  private func forget(_ mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    let gone = state.chatSend.messages.filter { $0.tab.mac == mac }.map(\.id)
    let effects = gone.map { end($0, &state) }
    state.chatSend.notices = state.chatSend.notices.filter { $0.key.mac != mac }
    state.chatSend.taken = state.chatSend.taken.filter { $0.key.mac != mac }
    return .merge(effects)
  }
}

extension ProjectsFeature.State {
  /// One message of a tab goes out at a time, and only while its conversation is on screen.
  func canSendMessage(in tab: ProjectsFeature.OpenTab) -> Bool {
    guard let mac = macs[id: tab.mac], !mac.isForgotten, mac.phase == .connected else { return false }
    return mac.shownRows(of: tab.tab) != nil && !chatSend.isSending(in: tab)
  }

  /// A message that waits for Face ID or its connection goes no further once the conversation shows it.
  var sayObjections: [TypingAction.ID: String] {
    guard let waiting = typing.waiting, waiting.message != nil, chatSend.message(waiting.id) == nil else { return [:] }
    return [waiting.id: "The conversation shows this message already."]
  }
}

extension MacConnectionFeature.State {
  func shownRows(of tab: MacSnapshot.Tab.ID) -> ChatRows? {
    chat.surroundings.place?.tab == tab ? chat.rows : nil
  }

  fileprivate func sayingSession(of tab: MacSnapshot.Tab.ID) -> String? {
    isStartedChat(tab) ? chatSession(of: tab) : snapshot?.tab(tab)?.runningSession
  }

  fileprivate func isFollowing(_ tab: MacSnapshot.Tab.ID) -> Bool {
    shownRows(of: tab) != nil && chat.channel?.hasOpened == true
  }
}

extension MacSnapshot.Tab {
  fileprivate var isClaudeWorking: Bool {
    claudeAgents.contains { $0.activity == .busy || $0.activity == .compacting }
  }
}
