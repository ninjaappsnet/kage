import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// Merge and close reach the Mac only through their confirmation.
extension PullRequestTests {
  @Test(arguments: Change.allCases)
  func aMergeOrCloseTappedWhenItCantBeAskedIsHeldBackAndNeverSent(change: Change) async throws {
    for action in [DevicePullRequestAction.merge, .close] {
      let phone = try await Self.unlocked()
      await phone.reports(change.news)
      await phone.tap(action)
      await phone.phone.waitForAlerts()
      #expect(phone.projects.alert == nil, "\(action) was asked about")
      #expect(phone.typing.requests == [], "\(action) was sent")
      #expect(phone.pullRequest?.notice == .init(text: change.reason(action), isProblem: true))
    }
  }

  @Test
  func noTapOnMergeOrCloseIsSentWithoutBeingAsked() throws {
    let place = MacWorktree(mac: UUID(), worktree: NewsPhone.place)
    let pullRequest = ForgePullRequest(
      number: 12, title: "Greet", state: .open, additions: nil, deletions: nil, isDraft: false,
      reviewDecision: nil, mergeable: "MERGEABLE", mergeStateStatus: nil, updatedAt: nil, mergedAt: nil,
      url: "https://example.com/pull/12", headRefName: nil, baseRefName: nil, commitsCount: nil, authorLogin: nil,
      statusCheckRollup: nil, mergeQueueEntry: nil, numberSigil: "#")
    let actions: [DevicePullRequestAction] = [.merge, .close, .markReady, .rerunFailedJobs]
    for action in actions {
      let ask = PullRequestsAction.Ask(place: place, number: 12, sigil: "#", action: action)
      for objection in [nil, "#12 changed meanwhile."] {
        for mac in [nil, "Studio"] {
          for shown in [nil, pullRequest] {
            let route = PullRequestRoute(ask, objection: objection, mac: mac, pullRequest: shown)
            let situation = "\(action), objection \(objection ?? "none"), mac \(mac ?? "none"), \(shown?.number ?? 0)"
            if let objection {
              #expect(route == .holdBack(objection), "\(situation)")
            } else if !action.needsConfirmation {
              #expect(route == .send, "\(situation)")
            } else if let mac, let shown {
              #expect(route == .confirm(shown, mac: mac), "\(situation)")
            } else {
              #expect(route != .send, "\(situation)")
              #expect(route.isHeldBack, "\(situation)")
            }
          }
        }
      }
    }
  }
}

extension PullRequestRoute {
  fileprivate var isHeldBack: Bool { if case .holdBack = self { true } else { false } }
}
