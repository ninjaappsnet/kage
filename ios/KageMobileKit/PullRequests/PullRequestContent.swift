import Foundation

/// What the pull request screen of a worktree shows.
struct PullRequestContent: Equatable {
  enum Shown: Equatable {
    case pullRequest(Details)
    case none(String)
    case olderMac(String)
  }

  struct Details: Equatable {
    var forge: ForgeWords
    var number: Int
    var sigil: String
    var heading: String
    var title: String
    var state: String
    var branches: String
    var author: String?
    var mergeReadiness: String?
    var checkSummary: String?
    var checks: [Check]
    var actions: [DevicePullRequestAction]
  }

  struct Check: Equatable, Identifiable {
    var id: Int
    var name: String
    var state: ForgePullRequestCheckState
  }

  struct Notice: Equatable {
    var text: String
    var isWorking = false
    var isProblem = false
  }

  var place: MacWorktree
  var mac: String
  var status: ConnectionStatus?
  var shown: Shown
  var notice: Notice?

  init?(_ projects: ProjectsFeature.State) {
    guard let place = projects.pullRequests.shown, let mac = projects.macs[id: place.mac], !mac.isForgotten else {
      return nil
    }
    (self.place, self.mac, status) = (place, mac.shownName, ConnectionStatus(mac))
    notice = projects.pullRequests.requests[place].map { Notice($0, on: mac.shownName) }
    let news = projects.reported(place)?.news
    guard let pullRequest = news?.pullRequest else {
      shown =
        news?.isReported == false
        ? .olderMac("\(mac.shownName)'s Kage is too old to report pull requests. Update Kage on that Mac.")
        : .none("\(mac.shownName) shows no pull request for this worktree.")
      return
    }
    shown = .pullRequest(Details(pullRequest))
  }
}

extension PullRequestContent.Details {
  init(_ pullRequest: ForgePullRequest) {
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    let summary = PullRequestCheckBreakdown(checks: checks).summaryText
    let mark = PullRequestMark(pullRequest)
    self.init(
      forge: pullRequest.forge, number: pullRequest.number, sigil: pullRequest.numberSigil, heading: mark.number,
      title: pullRequest.title, state: mark.state,
      branches: "\(pullRequest.baseRefName ?? "base") ← \(pullRequest.headRefName ?? "branch")",
      author: pullRequest.authorLogin,
      mergeReadiness: pullRequest.state == .open && !pullRequest.isDraft
        ? PullRequestMergeReadiness(pullRequest: pullRequest).label : nil,
      checkSummary: summary.isEmpty ? nil : summary,
      checks: checks.sorted { ($0.checkState.rank, $0.displayName) < ($1.checkState.rank, $1.displayName) }.enumerated()
        .map { PullRequestContent.Check(id: $0.offset, name: $0.element.displayName, state: $0.element.checkState) },
      actions: pullRequest.possibleActions)
  }
}

extension PullRequestContent.Notice {
  init(_ request: PullRequestsState.Request, on mac: String) {
    switch request.outcome {
    case .asked: self.init(text: "\(request.ask.underWay). Waiting for \(mac)…", isWorking: true)
    case .taken: self.init(text: "\(mac) took the request. If it fails there, \(mac) shows why.")
    case .failed(let reason): self.init(text: "\(request.ask.action.failure) \(reason)", isProblem: true)
    case .unknown(let reason), .outdated(let reason, _): self.init(text: reason, isProblem: true)
    }
  }
}

/// A pull request on its worktree's row.
struct PullRequestMark: Equatable {
  var number: String
  var state: String

  init(_ pullRequest: ForgePullRequest) {
    number = pullRequest.numberSigil + String(pullRequest.number)
    state =
      switch pullRequest.state {
      case .open: pullRequest.isDraft ? "Draft" : "Open"
      case .merged: "Merged"
      case .closed: "Closed"
      case .unknown(let name): name.capitalized
      }
  }
}

extension DevicePullRequestAction {
  func title(_ forge: ForgeWords) -> String {
    switch self {
    case .merge: "Merge \(forge.noun)"
    case .close: "Close \(forge.noun)"
    case .markReady: "Mark Ready for Review"
    case .rerunFailedJobs: "Re-run Failed Jobs"
    }
  }

  var symbol: String {
    switch self {
    case .merge: "arrow.triangle.merge"
    case .close: "xmark.circle"
    case .markReady: "checkmark.circle"
    case .rerunFailedJobs: "arrow.clockwise"
    }
  }

  fileprivate var failure: String {
    switch self {
    case .merge: "It wasn't merged."
    case .close: "It wasn't closed."
    case .markReady: "It wasn't marked ready."
    case .rerunFailedJobs: "The failed jobs weren't re-run."
    }
  }
}

extension PullRequestsAction.Ask {
  fileprivate var underWay: String {
    switch action {
    case .merge: "Merging \(name)"
    case .close: "Closing \(name)"
    case .markReady: "Marking \(name) ready for review"
    case .rerunFailedJobs: "Re-running failed jobs of \(name)"
    }
  }
}

extension ForgePullRequestCheckState {
  var label: String {
    switch self {
    case .success: "Successful"
    case .failure: "Failed"
    case .inProgress: "In progress"
    case .expected: "Expected"
    case .skipped: "Skipped"
    }
  }

  fileprivate var rank: Int {
    switch self {
    case .failure: 0
    case .inProgress: 1
    case .expected: 2
    case .skipped: 3
    case .success: 4
    }
  }
}

extension PullRequestsState {
  /// A request for this worktree's pull request went wrong and nothing newer was asked.
  func hasProblem(_ place: MacWorktree) -> Bool {
    switch requests[place]?.outcome {
    case .failed, .unknown, .outdated: true
    case .asked, .taken, nil: false
    }
  }
}
