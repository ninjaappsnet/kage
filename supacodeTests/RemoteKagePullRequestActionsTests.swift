import Foundation
import Testing

@testable import supacode

struct RemoteKagePullRequestActionsTests {
  private func pullRequest(checks: [ForgePullRequestStatusCheck]? = nil, url: String = "https://github.com/o/r/pull/7")
    -> ForgePullRequest
  {
    ForgePullRequest(
      number: 7, title: "T", state: .open, additions: nil, deletions: nil, isDraft: false, reviewDecision: nil,
      mergeable: nil, mergeStateStatus: nil, updatedAt: nil, mergedAt: nil, url: url, headRefName: nil,
      baseRefName: nil, commitsCount: nil, authorLogin: nil,
      statusCheckRollup: checks.map { ForgePullRequestStatusCheckRollup(checks: $0) }, mergeQueueEntry: nil
    )
  }

  @Test func openingAndCopyingUseTheSnapshotOnThisMac() throws {
    let failing = ForgePullRequestStatusCheck(
      name: "ci", detailsUrl: "https://ci/1", status: "COMPLETED", conclusion: "FAILURE")
    let proposal = pullRequest(checks: [
      ForgePullRequestStatusCheck(name: "ok", detailsUrl: "https://ci/0", status: "COMPLETED", conclusion: "SUCCESS"),
      failing,
    ])

    #expect(
      RemoteKagePullRequestActions.route(.openOnGithub, pullRequest: proposal)
        == .open(try #require(URL(string: proposal.url))))
    #expect(
      RemoteKagePullRequestActions.route(.openFailingCheckDetails, pullRequest: proposal)
        == .open(try #require(URL(string: "https://ci/1"))))
    #expect(RemoteKagePullRequestActions.route(.copyFailingJobURL, pullRequest: proposal) == .copy("https://ci/1"))
  }

  @Test func withoutAFailingCheckTheCheckActionsAreUnavailable() {
    let proposal = pullRequest(checks: [])
    #expect(RemoteKagePullRequestActions.route(.copyFailingJobURL, pullRequest: proposal) == .unavailable)
    #expect(RemoteKagePullRequestActions.route(.openFailingCheckDetails, pullRequest: proposal) == .unavailable)
  }

  @Test func changingThePullRequestRunsOnTheHostMergeAndCloseAfterAConfirmation() {
    let proposal = pullRequest()
    #expect(RemoteKagePullRequestActions.route(.merge, pullRequest: proposal) == .confirmOnHost)
    #expect(RemoteKagePullRequestActions.route(.close, pullRequest: proposal) == .confirmOnHost)
    #expect(RemoteKagePullRequestActions.route(.markReadyForReview, pullRequest: proposal) == .runOnHost)
    #expect(RemoteKagePullRequestActions.route(.rerunFailedJobs, pullRequest: proposal) == .runOnHost)
    #expect(RemoteKagePullRequestActions.route(.copyCiFailureLogs, pullRequest: proposal) == .unavailable)
  }

  @Test func capabilitiesFollowTheSigilAndNeverOfferCopyingCILogs() {
    let github = RemoteKagePullRequestActions.capabilities(numberSigil: "#")
    let gitlab = RemoteKagePullRequestActions.capabilities(numberSigil: "!")
    #expect(github.vocabulary == ForgeCapabilities.github.vocabulary)
    #expect(gitlab.vocabulary == ForgeCapabilities.gitlab.vocabulary)
    #expect(!github.canCopyCIFailureLogs)
    #expect(!gitlab.canCopyCIFailureLogs)
    #expect(github.mergeStrategies == ForgeCapabilities.github.mergeStrategies)
  }
}
