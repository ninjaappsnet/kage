import ComposableArchitecture
import Foundation

/// Answers the `host-claude-tab` socket query (`kage host claude-tab`, run by a
/// viewing Mac over SSH): validates against this Kage's state, replies, and
/// hands the work to `ClaudeAccountsFeature`. Thin; `HostClaudeTabRequest` and
/// the reducer carry the tests.
enum HostClaudeTabRuntime {
  @MainActor
  static func respond(
    params: [String: String],
    clientFD: Int32,
    terminalManager: WorktreeTerminalManager,
    store: StoreOf<AppFeature>
  ) {
    func refuse(_ message: String) {
      AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: message)
    }
    let request: HostClaudeTabRequest
    switch HostClaudeTabRequest.parse(params) {
    case .failure(let failure): return refuse(failure.message)
    case .success(let parsed): request = parsed
    }
    guard store.withState({ $0.claudeAccounts.file.account(id: request.accountID) }) != nil else {
      return refuse("This Mac has no Claude account \(request.accountID).")
    }
    func worktree(_ worktreeID: String) -> Worktree? {
      let worktree = store.withState { $0.repositories.repositories }.lazy
        .flatMap(\.worktrees)
        .first { $0.id.rawValue == worktreeID }
      guard let worktree, !worktree.isMissing, worktree.localWorkingDirectory != nil else { return nil }
      return worktree
    }
    switch request {
    case .assign(let tabID, let accountID):
      store.send(.claudeAccounts(.tabAssignmentRequested(tabID: tabID, accountID)))
    case .restart(let worktreeID, let tabID, let accountID):
      guard let worktree = worktree(worktreeID) else { return refuse("Worktree not found: \(worktreeID)") }
      guard terminalManager.tabCanRename(worktreeID: worktree.id, tabID: TabID(rawValue: tabID)) else {
        return refuse("That tab can't be restarted: it is gone or runs a script.")
      }
      store.send(
        .claudeAccounts(.restartTabConfirmed(accountID, worktree, tabID: TabID(rawValue: tabID), focus: false)))
    case .open(let worktreeID, let tabID, let accountID):
      guard let worktree = worktree(worktreeID) else { return refuse("Worktree not found: \(worktreeID)") }
      let phase = open(tabID, in: worktree, as: accountID, terminalManager: terminalManager, store: store)
      guard let phase else { return refuse("Kage couldn't open a tab in \(worktree.name).") }
      return answer(phase, tabID, clientFD: clientFD)
    }
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [])
  }

  @MainActor
  private static func open(
    _ tabID: UUID, in worktree: Worktree, as accountID: String, terminalManager: WorktreeTerminalManager,
    store: StoreOf<AppFeature>
  ) -> StartedClaudeTabs.Phase? {
    StartedClaudeTabs.open(tabID, exists: terminalManager.idExistsAnywhere(tabID)) {
      let accounts = store.withState { $0.claudeAccounts.$file }
      accounts.withLock { $0.tabAccountIDs[tabID.uuidString] = accountID }
      let isOpen = terminalManager.openTabBehind(in: worktree, id: tabID, command: "claude")
      if !isOpen { accounts.withLock { $0.tabAccountIDs[tabID.uuidString] = nil } }
      return isOpen
    }
  }

  /// An open tab is answered once its session exists, so the device's next snapshot already shows it. Without a
  /// session the tab is still there.
  @MainActor
  private static func answer(_ phase: StartedClaudeTabs.Phase, _ tabID: UUID, clientFD: Int32) {
    @Dependency(\.continuousClock) var clock
    Task { @MainActor in
      if phase == .open {
        _ = await HostTabRuntime.awaitSession(
          isRunning: { HostTabSessions.isRunning(surfaceID: tabID) }, clock: clock)
      }
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["tab": phase.rawValue]])
    }
  }
}

/// The `host-*` socket queries a viewing Mac sends over SSH, in one arm of
/// `SupacodeApp.handleQuery`.
@MainActor
enum HostQueryRuntime {
  static func respond(
    resource: String,
    params: [String: String],
    clientFD: Int32,
    terminalManager: WorktreeTerminalManager,
    store: StoreOf<AppFeature>,
    claudeRequests: ClaudeRequests = .shared,
    claudeChanges: @escaping ClaudeChangeAccess.Read = ClaudeChangeAccess.live
  ) {
    if resource == HostClaudeTabRequest.resource {
      HostClaudeTabRuntime.respond(params: params, clientFD: clientFD, terminalManager: terminalManager, store: store)
    } else if resource == HostNotificationsRequest.resource {
      HostNotificationsRuntime.respond(
        params: params, clientFD: clientFD, terminalManager: terminalManager, store: store)
    } else if resource == HostPullRequestRequest.resource {
      HostPullRequestRuntime.respond(params: params, clientFD: clientFD, store: store)
    } else if resource == HostRepositoryRequest.resource {
      HostRepositoryRuntime.respond(params: params, clientFD: clientFD, store: store)
    } else if resource == HostTabRequest.resource {
      HostTabRuntime.respond(params: params, clientFD: clientFD, terminalManager: terminalManager, store: store)
    } else if let query = ClaudeRequestQuery(rawValue: resource) {
      ClaudeRequestRuntime.respond(
        query, params: params, clientFD: clientFD, requests: claudeRequests, changes: claudeChanges,
        ownsTab: { surfaceID in store.withState { $0.ownsSurface(surfaceID) } },
        project: { surfaceID in store.withState { $0.projectFolder(ofSurface: surfaceID) } })
    } else {
      HostSnapshotRuntime.respond(params: params, clientFD: clientFD, store: store)
    }
  }
}
