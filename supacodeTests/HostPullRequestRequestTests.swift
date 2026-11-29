import Foundation
import Testing

@testable import supacode

// MARK: - The host's `host-pull-request` request.

struct HostPullRequestRequestTests {
  @Test func eachActionNamesTheWorktree() {
    let expected: [(String, HostPullRequestRequest.Action)] = [
      ("merge", .merge),
      ("close", .close),
      ("mark-ready", .markReady),
      ("rerun-failed-jobs", .rerunFailedJobs),
    ]
    for (name, action) in expected {
      #expect(
        HostPullRequestRequest.parse(["action": name, "worktreeID": "/tmp/repo/feature"])
          == .success(HostPullRequestRequest(action: action, worktreeID: "/tmp/repo/feature")))
    }
  }

  @Test func theWorktreeIDIsDecodedAsTheCLIEncodesIt() {
    #expect(
      HostPullRequestRequest.parse(["action": "merge", "worktreeID": "%2Ftmp%2Frepo%2Ffeature"])
        == .success(HostPullRequestRequest(action: .merge, worktreeID: "/tmp/repo/feature")))
  }

  @Test func malformedRequestsAreRefusedWithAReason() {
    #expect(HostPullRequestRequest.parse(["action": "merge"]) == .failure(.missing("worktreeID")))
    #expect(
      HostPullRequestRequest.parse(["action": "merge", "worktreeID": " "]) == .failure(.missing("worktreeID")))
    #expect(
      HostPullRequestRequest.parse(["action": "squash", "worktreeID": "/tmp/x"]) == .failure(.unknownAction("squash")))
    #expect(HostPullRequestRequest.parse(["worktreeID": "/tmp/x"]) == .failure(.unknownAction("")))
    #expect(HostPullRequestRequest.Failure.unknownAction("squash").message.contains("squash"))
    #expect(HostPullRequestRequest.Failure.missing("worktreeID").message.contains("worktreeID"))
  }

  @Test func actionsMapToTheInspectorsPullRequestActions() {
    #expect(HostPullRequestRequest.Action.merge.pullRequestAction == .merge)
    #expect(HostPullRequestRequest.Action.close.pullRequestAction == .close)
    #expect(HostPullRequestRequest.Action.markReady.pullRequestAction == .markReadyForReview)
    #expect(HostPullRequestRequest.Action.rerunFailedJobs.pullRequestAction == .rerunFailedJobs)
  }

  @Test func theViewerRunsHostPrWithTheEncodedWorktreeID() {
    #expect(
      RemoteKagePullRequestCommand.arguments(worktreeID: "/tmp/repo/feature", action: .markReady)
        == ["host", "pr", "mark-ready", "-w", WorktreeStatusQueryResponse.encoded(id: "/tmp/repo/feature")])
    #expect(
      RemoteKagePullRequestCommand.arguments(worktreeID: "/tmp/a b", action: .rerunFailedJobs).prefix(3)
        == ["host", "pr", "rerun-failed-jobs"])
  }
}
