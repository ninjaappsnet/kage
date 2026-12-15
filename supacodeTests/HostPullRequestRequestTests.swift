import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import SupacodeSettingsFeature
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

// MARK: - Acting on the host.

@MainActor
struct HostPullRequestRuntimeTests {
  private let worktree = Worktree(
    id: WorktreeID("/tmp/repo/greeting"), name: "greeting", detail: "detail",
    workingDirectory: URL(fileURLWithPath: "/tmp/repo/greeting"),
    repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"))

  private struct Answer {
    var isOK: Bool
    var error: String?
    var actions: [RepositoriesFeature.PullRequestAction]
  }

  @Test(arguments: HostPullRequestRequest.Action.allCases)
  func anActionForAnotherPullRequestThanTheWorktreesIsRefused(_ action: HostPullRequestRequest.Action) throws {
    let answer = try ask(["action": action.rawValue, "number": "150"], whileItHas: 151)
    #expect(!answer.isOK)
    #expect(answer.error == "That worktree has another pull request now, so nothing was done.")
    #expect(answer.actions == [])
  }

  @Test(arguments: HostPullRequestRequest.Action.allCases)
  func anActionForTheWorktreesPullRequestRuns(_ action: HostPullRequestRequest.Action) throws {
    let answer = try ask(["action": action.rawValue, "number": "151"], whileItHas: 151)
    #expect(answer.isOK)
    #expect(answer.actions == [action.pullRequestAction])
  }

  @Test func anOlderViewerNamesNoNumberAndItsActionRunsAsBefore() throws {
    let answer = try ask(["action": "merge"], whileItHas: 151)
    #expect(answer.isOK)
    #expect(answer.actions == [.merge])
  }

  @Test(arguments: ["", "0", "-151", "+151", "0151", "151 ", "#151", "one", "99999999999999999999"])
  func aNumberThatIsNoneIsRefusedInsteadOfIgnored(_ number: String) throws {
    let answer = try ask(["action": "merge", "number": number], whileItHas: 151)
    #expect(!answer.isOK)
    #expect(answer.error == "Not a pull request number: \"\(number)\".")
    #expect(answer.actions == [])
  }

  private func ask(_ params: [String: String], whileItHas number: Int) throws -> Answer {
    let repository = Repository(
      id: RepositoryID("/tmp/repo"), rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo", worktrees: [worktree])
    var repositories = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositories.sidebarItems[id: worktree.id]?.pullRequest = Self.pullRequest(number)
    let actions = LockIsolated<[RepositoriesFeature.PullRequestAction]>([])
    let store = Store(initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())) {
      Reduce<AppFeature.State, AppFeature.Action> { _, action in
        if case .repositories(.pullRequestAction(_, let action)) = action { actions.withValue { $0.append(action) } }
        return .none
      }
    }
    var ends: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    HostPullRequestRuntime.respond(
      params: params.merging(["worktreeID": worktree.id.rawValue]) { given, _ in given }, clientFD: ends[0],
      store: store)
    let reply = try FileHandle(fileDescriptor: ends[1], closeOnDealloc: true).readToEnd() ?? Data()
    let answer = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    return Answer(isOK: answer["ok"] as? Bool == true, error: answer["error"] as? String, actions: actions.value)
  }

  private static func pullRequest(_ number: Int) -> ForgePullRequest {
    ForgePullRequest(
      number: number, title: "PR", state: .open, additions: 0, deletions: 0, isDraft: false, reviewDecision: nil,
      mergeable: nil, mergeStateStatus: nil, updatedAt: nil, mergedAt: nil, url: "https://example.com/pull/\(number)",
      headRefName: "greeting", baseRefName: "main", commitsCount: 1, authorLogin: "octocat", statusCheckRollup: nil,
      mergeQueueEntry: nil)
  }
}
