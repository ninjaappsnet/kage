import ComposableArchitecture
import Foundation

/// New, start, close and Fit to This Screen for tabs, sent over the typing connection.
struct TabsPresenter: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action

  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    CombineReducers {
      Reduce { state, action in
        switch action {
        case .tabs(.newTapped(let mac, let worktree, let kind)): return open(kind, in: worktree, on: mac, &state)
        case .tabs(.startTapped(let tab)): return start(tab, &state)
        case .tabs(.closeTapped(let tab)): return ask(toClose: tab, &state)
        case .tabs(.fitTapped(let tab, let size)): return fit(tab, to: size, &state)
        case .alert(.presented(.closeTabConfirmed(let tab))): return close(tab, &state)
        case .typing(.delegate(.actionAnswered(let id, let result))): return take(ActionOutcome(result), of: id, &state)
        case .macs(.element(let mac, .snapshotAnswered(let generation, .success(.snapshot(let snapshot))))):
          settleStarts(of: mac, generation, snapshot, &state)
          return .none
        case .macs(.element(let mac, .forgotten)):
          state.tabs.forget(mac)
          state.takeBackQuestions { $0.isCloseQuestion(of: mac) }
          return .none
        case .onScreenChanged(false):
          state.tabs = TabsState()
          state.takeBackQuestions { $0.isCloseQuestion(of: nil) }
          return .none
        default:
          return .none
        }
      }
    }
  }

  private func open(
    _ kind: NewTabKind, in worktree: String, on mac: PairedMac.ID, _ state: inout State
  ) -> Effect<Action> {
    guard let connection = state.macs[id: mac] else { return .none }
    let name = connection.shownName
    guard let listed = connection.snapshot?.worktree(worktree) else {
      return report(.newTab, "This worktree isn't on \(name) any more.", &state)
    }
    if case .claudeAccount(let account) = kind,
      connection.snapshot?.claudeAccounts?.contains(where: { $0.id == account }) != true
    {
      return report(.newTab, "That Claude account isn't on \(name) any more.", &state)
    }
    let tab = uuid()
    let action = uuid()
    state.tabs.pending[action] = .new(mac)
    return run(action, on: mac, .newTab(worktreeID: listed.id, tabID: tab, kind.device))
  }

  private func start(_ tab: ProjectsFeature.OpenTab, _ state: inout State) -> Effect<Action> {
    guard let connection = state.macs[id: tab.mac], let found = connection.snapshot?.location(ofTab: tab.tab),
      found.tab.isSessionRunning == false, let tabID = UUID(uuidString: tab.tab)
    else { return .none }
    switch state.tabs.starts[tab]?.phase {
    case .sending, .answered: return .none
    case .failed, nil: break
    }
    let action = uuid()
    state.tabs.pending[action] = .start(tab)
    state.tabs.starts[tab] = TabsState.Start()
    return run(action, on: tab.mac, .startTab(worktreeID: found.worktree.id, tabID: tabID))
  }

  private func ask(toClose tab: ProjectsFeature.OpenTab, _ state: inout State) -> Effect<Action> {
    guard let connection = state.macs[id: tab.mac] else { return .none }
    guard let found = connection.snapshot?.location(ofTab: tab.tab) else {
      return report(.closeTab, "This tab isn't on \(connection.shownName) any more.", &state)
    }
    state.ask(Self.closeAlert(tab, title: found.tab.title, mac: connection.shownName))
    return .none
  }

  private func close(_ tab: ProjectsFeature.OpenTab, _ state: inout State) -> Effect<Action> {
    guard let connection = state.macs[id: tab.mac] else { return .none }
    guard let found = connection.snapshot?.location(ofTab: tab.tab), let tabID = UUID(uuidString: tab.tab) else {
      return report(.closeTab, "This tab isn't on \(connection.shownName) any more.", &state)
    }
    guard !state.tabs.pending.values.contains(.close(tab)) else { return .none }
    let action = uuid()
    state.tabs.pending[action] = .close(tab)
    return run(action, on: tab.mac, .closeTab(worktreeID: found.worktree.id, tabID: tabID))
  }

  private func fit(_ tab: ProjectsFeature.OpenTab, to size: TerminalSize, _ state: inout State) -> Effect<Action> {
    guard state.openTab == tab, let shown = TypingLockFeature.Surroundings(state).shown,
      !state.tabs.pending.values.contains(.fit(tab))
    else { return .none }
    let action = uuid()
    state.tabs.pending[action] = .fit(tab)
    let request = DeviceGateRequest.fit(session: shown.session, rows: size.rows, columns: size.columns)
    return .send(.typing(.run(TypingAction(id: action, mac: tab.mac, request: request, fits: shown))))
  }

  private func run(_ id: TypingAction.ID, on mac: PairedMac.ID, _ request: DeviceGateRequest) -> Effect<Action> {
    .send(.typing(.run(TypingAction(id: id, mac: mac, request: request))))
  }

  private func take(_ outcome: ActionOutcome, of id: TypingAction.ID, _ state: inout State) -> Effect<Action> {
    guard let pending = state.tabs.pending.removeValue(forKey: id) else { return .none }
    switch (pending, outcome) {
    case (.start(let tab), .carriedOut):
      guard state.tabs.starts[tab]?.phase == .sending else { return .none }
      let asked = state.macs[id: tab.mac]?.snapshotsAsked ?? 0
      state.tabs.starts[tab]?.phase = .answered(afterSnapshot: asked)
      return .none
    case (.start(let tab), .failed(let reason)), (.start(let tab), .unknown(let reason)):
      guard state.tabs.starts[tab]?.phase == .sending else { return .none }
      state.tabs.starts[tab]?.phase = .failed(reason)
      return .none
    case (.new, .carriedOut), (.fit, .carriedOut):
      return .none
    case (.fit(let tab), .failed(let reason)), (.fit(let tab), .unknown(let reason)):
      guard state.openTab == tab else { return .none }
      let isKageTooOld = reason == DeviceGateRefusal.unknownAction.message
      let name = state.macs[id: tab.mac]?.shownName ?? "this Mac"
      return report(
        .fit, isKageTooOld ? "Update Kage on \(name) to change a session's size from this device." : reason, &state)
    case (.new, .failed(let reason)), (.new, .unknown(let reason)):
      return report(.newTab, reason, &state)
    case (.close(let tab), .carriedOut):
      return state.openTab == tab ? .send(.tabOpened(nil)) : .none
    case (.close, .failed(let reason)), (.close, .unknown(let reason)):
      return report(.closeTab, reason, &state)
    }
  }

  private func settleStarts(
    of mac: PairedMac.ID, _ generation: Int, _ snapshot: MacSnapshot, _ state: inout State
  ) {
    guard let connection = state.macs[id: mac], connection.phase == .connected, generation == connection.generation
    else { return }
    for (tab, start) in state.tabs.starts where tab.mac == mac {
      guard let found = snapshot.location(ofTab: tab.tab) else {
        state.tabs.starts[tab] = nil
        continue
      }
      let isRunning = found.tab.isSessionRunning != false
      switch start.phase {
      case .sending: continue
      case .answered(let after) where connection.snapshotsAsked > after:
        state.tabs.starts[tab] =
          isRunning ? nil : TabsState.Start(phase: .failed("The tab didn't start on \(connection.shownName)."))
      case .answered: continue
      case .failed: if isRunning { state.tabs.starts[tab] = nil }
      }
    }
  }

  private func report(_ kind: Failure, _ message: String, _ state: inout State) -> Effect<Action> {
    if state.isOnScreen { state.report(Self.alert(kind, message)) }
    return .none
  }
}

extension TabsPresenter {
  enum Failure {
    case newTab
    case closeTab
    case fit

    var title: String {
      switch self {
      case .newTab: "Couldn't Open a New Tab"
      case .closeTab: "Couldn't Close Tab"
      case .fit: "Couldn't Fit to This Screen"
      }
    }
  }

  static func alert(_ failure: Failure, _ message: String) -> AlertState<ProjectsFeature.Action.Alert> {
    AlertState {
      TextState(failure.title)
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(message)
    }
  }

  static func closeAlert(
    _ tab: ProjectsFeature.OpenTab, title: String, mac: String
  ) -> AlertState<ProjectsFeature.Action.Alert> {
    AlertState {
      TextState("Close \(title.isEmpty ? "Tab" : title)?")
    } actions: {
      ButtonState(role: .destructive, action: .closeTabConfirmed(tab)) { TextState("Close Tab") }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState("Closing ends this tab's session on \(mac) and stops everything running in it.")
    }
  }
}

extension NewTabKind {
  fileprivate var device: DeviceNewTab {
    switch self {
    case .shell: .shell
    case .claude: .claude
    case .claudeAccount(let id): .claudeAccount(id)
    }
  }
}

extension ProjectsFeature.Action.Alert {
  fileprivate func isCloseQuestion(of mac: PairedMac.ID?) -> Bool {
    guard case .closeTabConfirmed(let tab) = self else { return false }
    return mac == nil || tab.mac == mac
  }
}
