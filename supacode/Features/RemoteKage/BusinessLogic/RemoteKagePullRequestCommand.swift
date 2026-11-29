import Foundation

/// The command line a viewing Kage runs on a host for a pull request action
/// (`host pr`). Pure, so the exact argv is testable; the caller prefixes the
/// host's CLI path like every other host command.
nonisolated enum RemoteKagePullRequestCommand {
  /// The host action behind an inspector action, nil for the ones that run on
  /// this Mac (open, copy) or not at all.
  static func hostAction(for action: RepositoriesFeature.PullRequestAction) -> HostPullRequestRequest.Action? {
    switch action {
    case .merge: .merge
    case .close: .close
    case .markReadyForReview: .markReady
    case .rerunFailedJobs: .rerunFailedJobs
    case .openOnGithub, .copyFailingJobURL, .copyCiFailureLogs, .openFailingCheckDetails: nil
    }
  }

  /// The CLI's `-w` takes the percent-encoded id it prints in `worktree list`.
  static func arguments(worktreeID: String, action: HostPullRequestRequest.Action) -> [String] {
    ["host", "pr", action.rawValue, "-w", WorktreeStatusQueryResponse.encoded(id: worktreeID)]
  }
}
