import ComposableArchitecture
import Foundation

/// Answers the `host-pull-request` socket query (`kage host pr`, run by a viewing
/// Mac over SSH). Dispatches the same `RepositoriesFeature` action the host's own
/// inspector sends, so no forge call is reimplemented. It replies once dispatched;
/// the viewer re-polls to see the result. Thin; `HostPullRequestRequest` carries the tests.
enum HostPullRequestRuntime {
  @MainActor
  static func respond(
    params: [String: String],
    clientFD: Int32,
    store: StoreOf<AppFeature>
  ) {
    func refuse(_ message: String) {
      AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: message)
    }
    let request: HostPullRequestRequest
    switch HostPullRequestRequest.parse(params) {
    case .failure(let failure): return refuse(failure.message)
    case .success(let parsed): request = parsed
    }
    let repositories = store.withState(\.repositories)
    let worktree = repositories.repositories.lazy
      .flatMap(\.worktrees)
      .first { $0.id.rawValue == request.worktreeID }
    guard let worktree else { return refuse("Worktree not found: \(request.worktreeID)") }
    // Without this the reducer would raise an alert on the host's screen instead of telling the viewer.
    guard let pullRequest = repositories.sidebarItems[id: worktree.id]?.pullRequest else {
      return refuse("That worktree has no pull request.")
    }
    guard request.isMeant(for: pullRequest.number) else {
      return refuse(HostPullRequestRequest.Failure.otherPullRequest.message)
    }
    store.send(.repositories(.pullRequestAction(worktree.id, request.action.pullRequestAction)))
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [])
  }
}
