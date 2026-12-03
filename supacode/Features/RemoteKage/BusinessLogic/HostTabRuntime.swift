import ComposableArchitecture
import Foundation

/// Answers the `host-tab` socket query (`kage host tab`, run by a viewing Mac
/// over SSH). Starting wakes the tab in its layout without selecting it, so
/// nothing changes on this Mac's screen; closing ends the tab like its own
/// close, without the confirmation (the viewer asked there).
enum HostTabRuntime {
  @MainActor
  static func respond(
    params: [String: String],
    clientFD: Int32,
    terminalManager: WorktreeTerminalManager,
    store: StoreOf<AppFeature>
  ) {
    func refuse(_ failure: HostTabRequest.Failure) {
      AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: failure.message)
    }
    let request: HostTabRequest
    switch HostTabRequest.parse(params) {
    case .failure(let failure): return refuse(failure)
    case .success(let parsed): request = parsed
    }
    let worktree = store.withState { $0.repositories.repositories }.lazy
      .flatMap(\.worktrees)
      .first { $0.id.rawValue == request.worktreeID }
    guard let worktree, !worktree.isMissing, worktree.localWorkingDirectory != nil else {
      return refuse(.worktreeNotFound(request.worktreeID))
    }
    @Dependency(\.continuousClock) var clock
    Task { @MainActor in
      let failure = await handle(
        request, worktree: worktree, terminalManager: terminalManager,
        isSessionRunning: { HostTabSessions.isRunning(surfaceID: $0) }, clock: clock)
      guard let failure else { return AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: []) }
      refuse(failure)
    }
  }

  /// Applies the request; a start is answered only once its session exists.
  @MainActor
  static func handle(
    _ request: HostTabRequest,
    worktree: Worktree,
    terminalManager: WorktreeTerminalManager,
    isSessionRunning: @escaping @Sendable (UUID) -> Bool,
    clock: any Clock<Duration>
  ) async -> HostTabRequest.Failure? {
    if let failure = apply(
      request, worktree: worktree, terminalManager: terminalManager, isSessionRunning: isSessionRunning)
    {
      return failure
    }
    guard case .start = request, let surfaceID = content(of: request, in: worktree, terminalManager)?.id.rawValue
    else { return nil }
    let started = await awaitSession(isRunning: { isSessionRunning(surfaceID) }, clock: clock)
    return started ? nil : .didNotStart
  }

  @MainActor
  private static func content(
    of request: HostTabRequest,
    in worktree: Worktree,
    _ terminalManager: WorktreeTerminalManager
  ) -> ContentSnapshot? {
    let tabID = TabID(rawValue: request.tabID)
    return terminalManager.layoutState(for: worktree.id)?.layout.pane(containingTab: tabID)?.tabs[id: tabID]?.content
  }

  static let sessionWait: Duration = .seconds(5)
  static let sessionPoll: Duration = .milliseconds(100)

  /// Waking a tab spawns its zmx session a moment later; a start is answered
  /// once the session exists, so the viewer's next snapshot already shows it.
  static func awaitSession(isRunning: @Sendable () -> Bool, clock: any Clock<Duration>) async -> Bool {
    var waited: Duration = .zero
    while !isRunning() {
      guard waited < sessionWait else { return false }
      try? await clock.sleep(for: sessionPoll)
      waited += sessionPoll
    }
    return true
  }

  /// Applies the request to the worktree's layout; nil when it was applied.
  @MainActor
  static func apply(
    _ request: HostTabRequest,
    worktree: Worktree,
    terminalManager: WorktreeTerminalManager,
    isSessionRunning: (UUID) -> Bool
  ) -> HostTabRequest.Failure? {
    guard let content = content(of: request, in: worktree, terminalManager) else {
      return .tabNotFound(request.tabID.uuidString)
    }
    switch request.effect(isSessionRunning: isSessionRunning(content.id.rawValue)) {
    case .wake(let tabID):
      terminalManager.sendLayout(worktree.id, .wakeTab(id: tabID))
    case .destroy(let tabID):
      terminalManager.handleCommand(.destroyTab(worktree, tabID: tabID, focusing: false))
    case nil:
      break
    }
    return nil
  }
}
