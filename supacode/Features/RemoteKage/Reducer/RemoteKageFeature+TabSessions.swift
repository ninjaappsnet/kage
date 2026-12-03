import ComposableArchitecture
import Foundation

/// Starting a not-started remote tab and closing one, from this Mac
/// (`kage host tab start|close`). The start flow is modelled in
/// `formal/remote-tab-start/RemoteTabStart.tla`: at most one start per tab is
/// on its way, a tab is attached only once a snapshot reports its session
/// running, and an answered start settles on the first snapshot fetched after
/// the answer.
extension RemoteKageFeature {
  @CasePathable
  enum TabSessionAction: Equatable {
    /// Ask the host to start the tab (Retry after a failure).
    case start(RemoteKageTabKey)
    case startAnswered(RemoteKageTabKey, RemoteKageError?)
    /// Close the tab on the host (confirmed by the view).
    case close(RemoteKageTabKey)
    case closeAnswered(RemoteKageTabKey, RemoteKageError?)
  }

  func tabSession(_ action: TabSessionAction, _ state: inout State) -> Effect<Action> {
    switch action {
    case .start(let key):
      return startTab(key, attachWhenRunning: false, &state)

    case .startAnswered(let key, let error):
      guard state.tabStarts[key]?.phase == .sending else { return .none }
      if let error {
        let hostName = state.host(key.hostID)?.name ?? "the host"
        state.tabStarts[key] = RemoteKageTabStart(phase: .failed(Self.startFailure(error, hostName: hostName)))
        return .none
      }
      let generation = state.fetchGenerations[key.hostID] ?? 0
      state.tabStarts[key]?.phase = .answered(afterGeneration: generation)
      return refreshSnapshot(key.hostID, &state)

    case .close(let key):
      guard !state.closingTabs.contains(key), let target = hostTabTarget(key, state) else { return .none }
      state.attachedTabs.remove(key)
      state.tabStarts[key]?.attachWhenRunning = false
      state.closingTabs.insert(key)
      return hostTab(.close, target, key) { .tabSessions(.closeAnswered(key, $0)) }

    case .closeAnswered(let key, let error):
      state.closingTabs.remove(key)
      if let error {
        let hostName = state.host(key.hostID)?.name ?? "the host"
        state.lastError = Self.closeFailure(error, hostName: hostName)
        return .none
      }
      return refreshSnapshot(key.hostID, &state)
    }
  }

  /// Sends a start unless one is on its way or answered.
  func startTab(_ key: RemoteKageTabKey, attachWhenRunning: Bool, _ state: inout State) -> Effect<Action> {
    switch state.tabStarts[key]?.phase {
    case .sending, .answered: return .none
    case .failed, nil: break
    }
    guard let target = hostTabTarget(key, state) else { return .none }
    state.tabStarts[key] = RemoteKageTabStart(phase: .sending, attachWhenRunning: attachWhenRunning)
    return hostTab(.start, target, key) { .tabSessions(.startAnswered(key, $0)) }
  }

  /// Settles answered starts against a snapshot of this host: a tab gone drops
  /// its start; a snapshot fetched after the answer ends it, attaching a tab
  /// Attach was pressed for once it reports the session running.
  func resolveTabStarts(
    of hostID: RemoteKageHost.ID,
    in snapshot: HostSnapshot,
    generation: Int,
    _ state: inout State
  ) -> Effect<Action> {
    var effects: [Effect<Action>] = []
    for (key, start) in state.tabStarts where key.hostID == hostID {
      guard let tab = RemoteKageSnapshotDiff.location(ofTab: key.tabID, in: snapshot)?.tab else {
        state.tabStarts[key] = nil
        continue
      }
      switch start.phase {
      case .sending:
        continue
      case .answered(let afterGeneration):
        guard generation > afterGeneration else { continue }
        guard tab.isSessionRunning != false else {
          let hostName = state.host(hostID)?.name ?? "the host"
          state.tabStarts[key] = RemoteKageTabStart(phase: .failed("The tab didn't start on \(hostName)."))
          continue
        }
        state.tabStarts[key] = nil
        if start.attachWhenRunning {
          state.attachedTabs.insert(key)
          state.screensInFlight.remove(key)
          effects.append(.cancel(id: CancelID.screen(key)))
        } else if state.shownTab == key {
          effects.append(refreshScreen(key, &state))
        }
      case .failed:
        if tab.isSessionRunning == true {
          state.tabStarts[key] = nil
        }
      }
    }
    return .merge(effects)
  }

  static func startFailure(_ error: RemoteKageError, hostName: String) -> String {
    error == .needsUpdate
      ? "Update Kage on \(hostName) to start its tabs from this Mac." : error.localizedDescription
  }

  static func closeFailure(_ error: RemoteKageError, hostName: String) -> String {
    error == .needsUpdate
      ? "Update Kage on \(hostName) to close its tabs from this Mac." : error.localizedDescription
  }

  private struct HostTabTarget {
    var host: RemoteKageHost
    var cliPath: String
    var worktreeID: String
  }

  private func hostTabTarget(_ key: RemoteKageTabKey, _ state: State) -> HostTabTarget? {
    guard let host = state.host(key.hostID),
      let snapshot = state.snapshot(for: key.hostID),
      let location = RemoteKageSnapshotDiff.location(ofTab: key.tabID, in: snapshot)
    else { return nil }
    let cliPath = (snapshot.cliPath ?? "").isEmpty ? RemoteKageCommand.defaultCLIPath : snapshot.cliPath ?? ""
    return HostTabTarget(host: host, cliPath: cliPath, worktreeID: location.worktreeID)
  }

  private func hostTab(
    _ command: RemoteKageTabCommand.Action,
    _ target: HostTabTarget,
    _ key: RemoteKageTabKey,
    answer: @escaping @Sendable (RemoteKageError?) -> Action
  ) -> Effect<Action> {
    @Dependency(\.remoteKageClient) var client
    return .run { [client] send in
      do {
        try await client.hostTab(target.host, target.cliPath, command, target.worktreeID, key.tabID)
        await send(answer(nil))
      } catch is CancellationError {
        return
      } catch {
        await send(answer(.wrapping(error)))
      }
    }
  }
}
