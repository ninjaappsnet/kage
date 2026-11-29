import ComposableArchitecture
import Foundation

/// Answers the `host-notifications` socket query (`kage host notifications`, run by
/// a viewing Mac over SSH). Goes through `WorktreeTerminalManager` so this Mac's own
/// rows and dock badge update too. Thin; `HostNotificationsRequest` carries the tests.
enum HostNotificationsRuntime {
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
    let request: HostNotificationsRequest
    switch HostNotificationsRequest.parse(params) {
    case .failure(let failure): return refuse(failure.message)
    case .success(let parsed): request = parsed
    }
    let worktreeID: String
    switch request {
    case .read(let id, _), .dismiss(let id, _): worktreeID = id
    }
    let worktree = store.repositories.repositories.lazy
      .flatMap(\.worktrees)
      .first { $0.id.rawValue == worktreeID }
    guard let worktree else { return refuse("Worktree not found: \(worktreeID)") }
    // An unknown notification id is not an error: the viewer's snapshot may be a poll behind.
    switch request {
    case .read(_, let notificationID?):
      terminalManager.markNotificationRead(worktreeID: worktree.id, notificationID: notificationID)
    case .read(_, nil):
      terminalManager.hostIfExists(for: worktree.id)?.markAllNotificationsRead()
    case .dismiss(_, let notificationID?):
      terminalManager.dismissNotification(worktreeID: worktree.id, notificationID: notificationID)
    case .dismiss(_, nil):
      terminalManager.hostIfExists(for: worktree.id)?.dismissAllNotifications()
    }
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [])
  }
}
