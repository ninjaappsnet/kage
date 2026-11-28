import Foundation
import IdentifiedCollections

extension DevCleanupInputs {
  /// This Mac's local git repositories and every online remote host's git
  /// repositories (from its last snapshot).
  static func make(
    repositories: IdentifiedArrayOf<Repository>,
    remoteKage: RemoteKageFeature.State
  ) -> DevCleanupInputs {
    DevCleanupInputs(
      localRoots:
        repositories
        .filter { $0.isGitRepository && $0.host == nil }
        .map { $0.rootURL.path(percentEncoded: false) },
      hosts: remoteKage.hosts.compactMap { host in
        guard let state = remoteKage.hostStates[host.id], state.status == .online,
          let snapshot = state.lastSnapshot
        else { return nil }
        let roots = snapshot.repositories.filter(\.isGitRepository).map(\.rootPath)
        return roots.isEmpty ? nil : RemoteHostInput(host: host, repositoryRoots: roots)
      }
    )
  }

  /// Merged-or-not per worktree path; nil for a worktree without a pull request.
  static func pullRequestStates(_ pullRequests: [Worktree.ID: ForgePullRequest?]) -> [String: Bool?] {
    var states: [String: Bool?] = [:]
    for (worktreeID, pullRequest) in pullRequests {
      guard let path = DevCleanupScript.normalized(worktreeID.rawValue) else { continue }
      states[path] = .some(pullRequest.map { $0.state == .merged })
    }
    return states
  }

  /// The root of the local git repository holding `worktreeID`, if any.
  static func localRoot(containing worktreeID: Worktree.ID, in repositories: IdentifiedArrayOf<Repository>) -> String? {
    guard
      let repository = repositories.first(where: { $0.worktrees[id: worktreeID] != nil }),
      repository.isGitRepository, repository.host == nil
    else { return nil }
    return repository.rootURL.path(percentEncoded: false)
  }
}
