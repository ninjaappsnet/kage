import Foundation

/// What a pull request action from the remote git pane does: actions that only
/// need the snapshot's data (open, copy) run on this Mac; actions that change
/// the pull request run on the host with its own forge login, merge and close
/// after a confirmation here (the host's own path asks nothing).
enum RemoteKagePullRequestActions {
  enum Route: Equatable {
    case open(URL)
    case copy(String)
    case confirmOnHost
    case runOnHost
    case unavailable
  }

  static func route(_ action: RepositoriesFeature.PullRequestAction, pullRequest: ForgePullRequest) -> Route {
    let failingDetailsURL = (pullRequest.statusCheckRollup?.checks ?? [])
      .first { $0.checkState == .failure && $0.detailsUrl?.isEmpty == false }?
      .detailsUrl
    switch action {
    case .openOnGithub:
      return URL(string: pullRequest.url).map(Route.open) ?? .unavailable
    case .openFailingCheckDetails:
      return failingDetailsURL.flatMap(URL.init(string:)).map(Route.open) ?? .unavailable
    case .copyFailingJobURL:
      return failingDetailsURL.map(Route.copy) ?? .unavailable
    case .merge, .close:
      return .confirmOnHost
    case .markReadyForReview, .rerunFailedJobs:
      return .runOnHost
    case .copyCiFailureLogs:
      // Needs the forge CLI against the host's checkout; not offered remotely.
      return .unavailable
    }
  }

  /// The forge's capabilities minus what can't run from here (copying CI
  /// logs fetches them with this Mac's forge CLI), picked by the number sigil
  /// the host stamped ("!" is GitLab).
  static func capabilities(numberSigil: String) -> ForgeCapabilities {
    let base: ForgeCapabilities = numberSigil == "!" ? .gitlab : .github
    return ForgeCapabilities(
      mergeStrategies: base.mergeStrategies,
      providesDetailTier: false,
      canMarkReady: base.canMarkReady,
      canRerunChecks: base.canRerunChecks,
      canCopyCIFailureLogs: false,
      reviewStatusSupport: base.reviewStatusSupport,
      vocabulary: base.vocabulary
    )
  }
}
