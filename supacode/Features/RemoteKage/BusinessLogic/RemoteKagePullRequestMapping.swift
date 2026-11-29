import Foundation

/// Turns the pull request a host reports (`HostSnapshot.PullRequest`, a wire
/// copy owned by the fork) back into the `ForgePullRequest` the status button
/// and git pane already render, so those views need no remote-only variant.
nonisolated enum RemoteKagePullRequestMapping {
  static func forgePullRequest(_ pullRequest: HostSnapshot.PullRequest) -> ForgePullRequest {
    ForgePullRequest(
      number: pullRequest.number,
      title: pullRequest.title,
      state: PullRequestState(rawValue: pullRequest.state),
      additions: pullRequest.additions,
      deletions: pullRequest.deletions,
      isDraft: pullRequest.isDraft,
      reviewDecision: pullRequest.reviewDecision,
      mergeable: pullRequest.mergeable,
      mergeStateStatus: pullRequest.mergeStateStatus,
      // Not on the wire: the host sends what the badge and panes read, no dates.
      updatedAt: nil,
      mergedAt: nil,
      url: pullRequest.url,
      headRefName: pullRequest.headRefName,
      baseRefName: pullRequest.baseRefName,
      commitsCount: pullRequest.commitsCount,
      authorLogin: pullRequest.authorLogin,
      // Nil means the host has no rollup, which is not the same as an empty one.
      statusCheckRollup: pullRequest.checks.map { checks in
        ForgePullRequestStatusCheckRollup(
          checks: checks.map {
            ForgePullRequestStatusCheck(
              name: $0.name,
              detailsUrl: $0.detailsUrl,
              status: $0.status,
              conclusion: $0.conclusion,
              state: $0.state
            )
          })
      },
      mergeQueueEntry: nil,
      numberSigil: pullRequest.numberSigil
    )
  }
}
