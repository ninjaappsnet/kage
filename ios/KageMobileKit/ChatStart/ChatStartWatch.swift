import ComposableArchitecture
import Foundation

/// Looks after every step whether the first message of a new conversation may go out now, or whether something came
/// between since its tap, which ends the wait for good.
struct ChatStartWatch: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action
  typealias OpenTab = ProjectsFeature.OpenTab

  @Dependency(\.date) var date

  var body: some Reducer<State, Action> {
    Reduce { state, _ in
      if let look = state.chatStart.look, look.tab != state.openTab { state.chatStart.look = nil }
      if let id = state.chatStart.withdrawn, state.chatSend.message(id) == nil { state.chatStart.withdrawn = nil }
      let effects = state.chatStart.starts.map { follow($0.value, in: $0.key, &state) }
      state.tellStarts()
      return .merge(effects)
    }
  }

  private func follow(
    _ start: ChatStartState.Start, in place: MacWorktree, _ state: inout State
  ) -> Effect<Action> {
    guard let id = start.tab else { return .none }
    let tab = OpenTab(place, id)
    switch start.phase {
    case .writing, .opening: return .none
    case .waiting(let wait): return follow(wait, for: tab, in: place, &state)
    case .sending(let message): withdrawIfNeeded(message, in: tab, &state)
    case .resting: break
    }
    if state.isUsed(tab) {
      state.chatStart.starts[place] = nil
      if let told = start.told, state.chatSend.notices[tab] == told { state.chatSend.notices[tab] = .begunAlready }
    } else if !state.chatSend.isSending(in: tab) {
      state.chatStart.starts[place]?.phase = .resting
    }
    return .none
  }

  /// The timer of the patience stands still while the app is suspended.
  private func hasRunOut(_ wait: ChatStartState.Wait) -> Bool {
    Duration.seconds(date.now.timeIntervalSince(wait.began)) >= ChatStartPresenter.patience
  }

  private func follow(
    _ wait: ChatStartState.Wait, for tab: OpenTab, in place: MacWorktree, _ state: inout State
  ) -> Effect<Action> {
    var wait = wait
    if state.chatOnScreen(of: tab) != nil { wait.wasOnScreen = true }
    if state.chatStart.look?.isCovered == false { wait.wasUncovered = true }
    state.chatStart.starts[place]?.phase = .waiting(wait)
    if state.isUsed(tab) {
      state.chatStart.starts[place] = nil
      if state.drafts[tab] != nil { state.chatSend.notices[tab] = .begunAlready }
      return endPatience(in: place)
    }
    if state.isBetween(wait, for: tab) || hasRunOut(wait) {
      state.chatStart.starts[place]?.phase = .resting
      if state.drafts[tab] != nil, let id = state.chatStart.starts[place]?.tab {
        state.tellStarted(id, in: place, .sendIt)
      }
      return endPatience(in: place)
    }
    guard state.isReady(wait, for: tab) else { return .none }
    let sending = ChatSendPresenter().send(wait.text, in: tab, turn: wait.turn, &state)
    let message = state.chatSend.messages(in: tab).last?.id
    state.chatStart.starts[place]?.phase = message.map { .sending($0) } ?? .resting
    return .merge(endPatience(in: place), sending)
  }

  private func endPatience(in place: MacWorktree) -> Effect<Action> {
    .cancel(id: ChatStartPresenter.CancelID.patience(place))
  }

  /// A message that still waits for its connection is as good as one that waits for Claude.
  private func withdrawIfNeeded(_ message: SentMessage.ID, in tab: OpenTab, _ state: inout State) {
    guard state.typing.waiting?.id == message, !state.isLooked(at: tab) else { return }
    state.chatStart.withdrawn = message
  }
}

extension ProjectsFeature.State {
  /// Says in the box of a start's tab why its message is still there.
  mutating func tellStarted(_ tab: UUID, in place: MacWorktree, _ notice: ChatSendState.Notice) {
    chatSend.notices[ProjectsFeature.OpenTab(place, tab)] = notice
    chatStart.starts[place]?.told = notice
  }

  /// Beside a message that is still there stands the reason the chat gives, and once Claude takes messages what to do.
  /// That Claude wasn't ready for a tap gives way to it as soon as the Mac says that Claude is starting.
  mutating func tellStarts() {
    for (place, start) in chatStart.starts {
      guard let id = start.tab else { continue }
      let tab = ProjectsFeature.OpenTab(place, id)
      guard let now = chatSend.notices[tab], now == start.told || now.isOfAClaudeNotReady,
        let notice = noticeOfStart(in: tab, after: now), notice != now
      else { continue }
      tellStarted(id, in: place, notice)
    }
  }

  private func noticeOfStart(
    in tab: ProjectsFeature.OpenTab, after now: ChatSendState.Notice
  ) -> ChatSendState.Notice? {
    if takesMessages(in: tab) { return now.isOfAClaudeNotReady ? nil : .readyNow }
    guard chatOnScreen(of: tab) != nil, let mac = macs[id: tab.mac] else { return nil }
    if now.isOfAClaudeNotReady, mac.chat.start == nil { return nil }
    let content = ChatContent(mac, hasCard: hasLiveCard(in: tab))
    let staysUntilThen = now == .readyNow || now.isOfAClaudeNotReady
    return staysUntilThen && !content.tellsOfStart ? nil : .notReady(content.startReason)
  }

  private func takesMessages(in tab: ProjectsFeature.OpenTab) -> Bool {
    guard let chat = chatOnScreen(of: tab), macs[id: tab.mac]?.phase == .connected else { return false }
    return chat.channel?.hasOpened == true && chat.rows != nil && chat.start == nil
  }

  /// Why a first message that something came between goes no further.
  var startObjections: [TypingAction.ID: String] {
    chatStart.withdrawn.map { [$0: ChatSendState.Notice.somethingCameBetween] } ?? [:]
  }

  /// The tab's conversation has a message, or may have one. From then on it is a chat like any other.
  fileprivate func isUsed(_ tab: ProjectsFeature.OpenTab) -> Bool {
    if chatSend.messages(in: tab).contains(where: { $0.phase != .sending }) { return true }
    guard let rows = chatOnScreen(of: tab)?.rows else { return false }
    return !rows.lines.isEmpty || rows.hasOlder
  }

  /// The tab's chat is on screen with nothing in front of its box.
  fileprivate func isLooked(at tab: ProjectsFeature.OpenTab) -> Bool {
    isOnScreen && isAllowed && chatOnScreen(of: tab) != nil && chatStart.look?.isCovered == false
  }

  fileprivate func isBetween(_ wait: ChatStartState.Wait, for tab: ProjectsFeature.OpenTab) -> Bool {
    guard isOnScreen, isAllowed, typing.lock == .unlocked, typing.turn == wait.turn, drafts[tab] == wait.text else {
      return true
    }
    if wait.wasOnScreen, chatOnScreen(of: tab) == nil { return true }
    return wait.wasUncovered && chatStart.look?.isCovered != false
  }

  fileprivate func isReady(_ wait: ChatStartState.Wait, for tab: ProjectsFeature.OpenTab) -> Bool {
    guard isLooked(at: tab), let mac = macs[id: tab.mac], mac.phase == .connected else { return false }
    return mac.chat.channel?.hasOpened == true && mac.chat.rows != nil
  }
}
