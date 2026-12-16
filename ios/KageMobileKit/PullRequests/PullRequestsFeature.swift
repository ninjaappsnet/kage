import ComposableArchitecture
import Foundation

/// The pull request screen over the projects, and what was asked of each worktree's pull request.
@ObservableState
struct PullRequestsState: Equatable {
  struct Request: Equatable {
    enum Outcome: Equatable {
      case asked
      case taken
      case failed(String)
      case unknown(String)
      /// It wasn't sent, because the pull request on screen is no longer the one in the question or can't take it.
      case outdated(String, shown: ForgePullRequest?)
    }

    var id: UUID
    var ask: PullRequestsAction.Ask
    /// The pull request as it was when the request was made.
    var pullRequest: ForgePullRequest?
    var outcome = Outcome.asked

    /// What is said about a pull request holds until it is merged, closed, replaced or gone.
    func holds(for current: ForgePullRequest?) -> Bool {
      switch outcome {
      case .asked: true
      case .taken: current == pullRequest
      case .failed, .unknown: Self.isSame(current, pullRequest)
      case .outdated(_, let shown): Self.isSame(current, shown)
      }
    }

    private static func isSame(_ one: ForgePullRequest?, _ other: ForgePullRequest?) -> Bool {
      one?.number == other?.number && one?.state == other?.state
    }
  }

  var shown: MacWorktree?
  /// The question on screen or waiting for it. Only its own answer counts, and only once.
  var asking: PullRequestsAction.Ask?
  var requests: [MacWorktree: Request] = [:]
}

@CasePathable
public enum PullRequestsAction: Equatable, Sendable {
  public struct Ask: Equatable, Sendable {
    var place: MacWorktree
    var number: Int
    var sigil: String
    var action: DevicePullRequestAction
  }

  case shownChanged(MacWorktree?)
  case tapped(Ask)
  case noticeDismissed(MacWorktree)
}

struct PullRequestsPresenter: Reducer {
  @Dependency(\.uuid) var uuid

  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    Reduce { state, action in
      switch action {
      case .pullRequests(.shownChanged(let place)):
        state.pullRequests.shown = place
        takeBackQuestion(&state)
        return .none

      case .pullRequests(.tapped(let ask)):
        return take(ask, &state)

      case .pullRequests(.noticeDismissed(let place)):
        if state.pullRequests.requests[place]?.outcome != .asked { state.pullRequests.requests[place] = nil }
        return .none

      case .alert(.presented(.pullRequestConfirmed(let ask))):
        defer { state.pullRequests.asking = nil }
        return state.pullRequests.asking == ask ? run(ask, &state) : .none

      case .alert(.dismiss):
        if !state.isAsking(where: \.isPullRequestConfirmed) { state.pullRequests.asking = nil }
        return .none

      case .typing(.delegate(.actionAnswered(let id, let result))):
        take(result, of: id, &state)
        return .none

      case .macs(.element(let id, _)):
        forgetWhatNoLongerHolds(id, &state)
        return .none

      case .allowedChanged(false), .onScreenChanged(false):
        takeBackQuestion(&state)
        return .none

      case .forgetFinished(let id, .success):
        if state.pullRequests.asking?.place.mac == id { takeBackQuestion(&state) }
        for place in state.pullRequests.requests.keys where place.mac == id { state.pullRequests.requests[place] = nil }
        if state.pullRequests.shown?.mac == id { state.pullRequests.shown = nil }
        return .none

      default:
        return .none
      }
    }
  }

  private func takeBackQuestion(_ state: inout ProjectsFeature.State) {
    state.pullRequests.asking = nil
    state.takeBackQuestions(where: \.isPullRequestConfirmed)
  }

  private func take(
    _ ask: PullRequestsAction.Ask, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    guard state.pullRequests.asking == nil, state.pullRequests.requests[ask.place]?.outcome != .asked else {
      return .none
    }
    let route = PullRequestRoute(
      ask, objection: state.objection(to: ask), mac: state.macs[id: ask.place.mac]?.shownName,
      pullRequest: state.reported(ask.place)?.news.pullRequest)
    switch route {
    case .send:
      return run(ask, &state)
    case .holdBack(let reason):
      holdBack(record(ask, &state), because: reason, &state)
      return .none
    case .confirm(let pullRequest, let mac):
      state.pullRequests.asking = ask
      state.ask(Self.confirmation(ask, pullRequest, on: mac))
      return .none
    }
  }

  private func run(
    _ ask: PullRequestsAction.Ask, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    let request = record(ask, &state)
    if let objection = state.objection(to: ask) {
      holdBack(request, because: objection, &state)
      return .none
    }
    let action = TypingAction(
      id: request.id, mac: ask.place.mac,
      request: .pullRequest(worktreeID: ask.place.worktree, number: ask.number, ask.action))
    return .send(.typing(.run(action)))
  }

  private func record(
    _ ask: PullRequestsAction.Ask, _ state: inout ProjectsFeature.State
  ) -> PullRequestsState.Request {
    let request = PullRequestsState.Request(
      id: uuid(), ask: ask, pullRequest: state.reported(ask.place)?.news.pullRequest)
    state.pullRequests.requests[ask.place] = request
    return request
  }

  private func take(
    _ result: Result<KageSSHOutput, any Error>, of id: TypingAction.ID, _ state: inout ProjectsFeature.State
  ) {
    guard let (place, request) = state.pullRequests.requests.first(where: { $0.value.id == id }),
      request.outcome == .asked
    else { return }
    if case .failure(TypingActionProblem.outdated(let reason)) = result {
      return holdBack(request, because: reason, &state)
    }
    let outcome: PullRequestsState.Request.Outcome =
      switch ActionOutcome(result, lockedBecause: state.typing.problem) {
      case .carriedOut: .taken
      case .failed(let reason): .failed(reason)
      case .unknown(let reason): .unknown(reason)
      }
    state.pullRequests.requests[place]?.outcome = outcome
    forgetWhatNoLongerHolds(place.mac, &state)
  }

  /// Without its pull request a worktree has no place on the list to say it, and may be gone itself.
  private func holdBack(
    _ request: PullRequestsState.Request, because reason: String, _ state: inout ProjectsFeature.State
  ) {
    let place = request.ask.place
    let shown = state.reported(place)?.news.pullRequest
    guard shown != nil || state.pullRequests.shown == place else {
      state.pullRequests.requests[place] = nil
      return state.report(Self.nothingSent(to: state.macs[id: place.mac]?.shownName ?? "the Mac", reason))
    }
    state.pullRequests.requests[place]?.outcome = .outdated(reason, shown: shown)
  }

  private func forgetWhatNoLongerHolds(_ mac: PairedMac.ID, _ state: inout ProjectsFeature.State) {
    for (place, request) in state.pullRequests.requests where place.mac == mac {
      if !request.holds(for: state.reported(place)?.news.pullRequest) { state.pullRequests.requests[place] = nil }
    }
  }

  private static func confirmation(
    _ ask: PullRequestsAction.Ask, _ pullRequest: ForgePullRequest, on mac: String
  ) -> AlertState<ProjectsFeature.Action.Alert> {
    let isClosing = ask.action == .close
    let forge = pullRequest.forge
    return AlertState {
      TextState("\(isClosing ? "Close" : "Merge") \(ask.name) on \(mac)?")
    } actions: {
      ButtonState(role: isClosing ? .destructive : nil, action: .pullRequestConfirmed(ask)) {
        TextState(isClosing ? "Close \(forge.noun)" : "Merge")
      }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState(
        "“\(pullRequest.shortTitle)”. \(mac) runs it with its own \(forge.name) login. If it fails, \(mac) shows why.")
    }
  }

  private static func nothingSent(to mac: String, _ reason: String) -> AlertState<ProjectsFeature.Action.Alert> {
    AlertState {
      TextState("Nothing Was Sent to \(mac)")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(reason)
    }
  }
}

enum PullRequestRoute: Equatable {
  case send
  case confirm(ForgePullRequest, mac: String)
  case holdBack(String)

  init(_ ask: PullRequestsAction.Ask, objection: String?, mac: String?, pullRequest: ForgePullRequest?) {
    self =
      if let objection {
        .holdBack(objection)
      } else if !ask.action.needsConfirmation {
        .send
      } else if let mac, let pullRequest {
        .confirm(pullRequest, mac: mac)
      } else {
        .holdBack("\(mac ?? "The Mac") no longer shows \(ask.name) for this worktree. \(ask.action.notDone)")
      }
  }
}

extension ProjectsFeature.Action.Alert {
  fileprivate var isPullRequestConfirmed: Bool { if case .pullRequestConfirmed = self { true } else { false } }
}

extension ProjectsFeature.State {
  /// Why an action may not be sent, going by what the Mac reported last: it is for the pull request in the question.
  func objection(to ask: PullRequestsAction.Ask) -> String? {
    let mac = macs[id: ask.place.mac]?.shownName ?? "The Mac"
    guard let current = reported(ask.place)?.news.pullRequest else {
      return "\(mac) no longer shows \(ask.name) for this worktree. \(ask.action.notDone)"
    }
    guard current.number == ask.number else {
      return "\(ask.name) was replaced by \(current.numberSigil)\(current.number). \(ask.action.notDone)"
    }
    guard !current.possibleActions.contains(ask.action) else { return nil }
    switch current.state {
    case .merged: return "\(ask.name) was merged already. Nothing was sent to \(mac)."
    case .closed: return "\(ask.name) was closed already. Nothing was sent to \(mac)."
    case .open, .unknown:
      let readiness = PullRequestMergeReadiness(pullRequest: current)
      guard ask.action == .merge, readiness.blockingReason != nil else {
        return "\(ask.name) changed meanwhile. \(ask.action.notDone)"
      }
      return "\(ask.name) can't be merged now: \(readiness.label). \(ask.action.notDone)"
    }
  }
}

extension PullRequestsAction.Ask {
  var name: String { "\(sigil)\(number)" }
}

/// GitHub's or GitLab's words, told apart by how the Mac writes the number.
struct ForgeWords: Equatable {
  var noun: String
  var name: String
}

extension ForgePullRequest {
  private static let longestShortTitle = 120

  var forge: ForgeWords {
    numberSigil == "!"
      ? ForgeWords(noun: "Merge Request", name: "GitLab") : ForgeWords(noun: "Pull Request", name: "GitHub")
  }

  /// The title on one line, short enough for a question to keep its buttons on screen, and without the marks that
  /// would turn the direction of the words after it.
  fileprivate var shortTitle: String {
    let readable = String(String.UnicodeScalarView(title.unicodeScalars.filter { !$0.properties.isBidiControl }))
    let line = readable.split(whereSeparator: \.isNewline).joined(separator: " ")
    return line.count > Self.longestShortTitle ? line.prefix(Self.longestShortTitle) + "…" : line
  }
}

extension DevicePullRequestAction {
  var needsConfirmation: Bool { self == .merge || self == .close }

  fileprivate var notDone: String {
    switch self {
    case .merge: "Nothing was merged."
    case .close: "Nothing was closed."
    case .markReady: "Nothing was marked ready."
    case .rerunFailedJobs: "No jobs were re-run."
    }
  }
}

extension ForgePullRequest {
  /// What the Mac's own inspector offers for a pull request in this state.
  var possibleActions: [DevicePullRequestAction] {
    guard state == .open else { return [] }
    let hasFailedChecks = PullRequestCheckBreakdown(checks: statusCheckRollup?.checks ?? []).failed > 0
    let offers: [(DevicePullRequestAction, Bool)] = [
      (.merge, !isDraft && PullRequestMergeReadiness(pullRequest: self).blockingReason == nil),
      (.markReady, isDraft), (.rerunFailedJobs, hasFailedChecks), (.close, true),
    ]
    return offers.filter(\.1).map(\.0)
  }
}
