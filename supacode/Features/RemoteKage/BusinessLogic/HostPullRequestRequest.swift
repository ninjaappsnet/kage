import Foundation

/// What a viewing Mac asks of a worktree's pull request through `kage host pr`
/// (socket query `host-pull-request`). The parameter names and action spellings
/// are the CLI's (`HostCommand.PullRequest`); keep both sides in step.
nonisolated struct HostPullRequestRequest: Equatable, Sendable {
  /// The actions a viewer may run. Opening on GitHub and copying are viewer-side
  /// and need nothing from the host, so they are not here.
  enum Action: String, CaseIterable, Equatable, Sendable {
    case merge
    case close
    case markReady = "mark-ready"
    case rerunFailedJobs = "rerun-failed-jobs"

    /// The inspector's own action, so a remote click runs exactly what a local one does.
    var pullRequestAction: RepositoriesFeature.PullRequestAction {
      switch self {
      case .merge: .merge
      case .close: .close
      case .markReady: .markReadyForReview
      case .rerunFailedJobs: .rerunFailedJobs
      }
    }
  }

  var action: Action
  var worktreeID: String

  static let resource = "host-pull-request"

  enum Failure: Error, Equatable, Sendable {
    case unknownAction(String)
    case missing(String)

    var message: String {
      switch self {
      case .unknownAction(let action): "Unknown pull request action \"\(action)\"."
      case .missing(let field): "Missing \(field)."
      }
    }
  }

  static func parse(_ params: [String: String]) -> Result<Self, Failure> {
    let name = params["action"] ?? ""
    guard let action = Action(rawValue: name) else { return .failure(.unknownAction(name)) }
    guard let encoded = params["worktreeID"]?.trimmingCharacters(in: .whitespacesAndNewlines), !encoded.isEmpty else {
      return .failure(.missing("worktreeID"))
    }
    // The CLI passes the worktree id as `worktree list` prints it (percent-encoded).
    return .success(Self(action: action, worktreeID: encoded.removingPercentEncoding ?? encoded))
  }
}
