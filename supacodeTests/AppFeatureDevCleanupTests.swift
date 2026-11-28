import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureDevCleanupTests {
  private static let rootURL = URL(fileURLWithPath: "/tmp/repo")
  private static let worktree = Worktree(
    id: "/tmp/repo/wt-feature",
    name: "feature",
    detail: "",
    workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-feature"),
    repositoryRootURL: rootURL
  )

  private static func pullRequest(_ state: PullRequestState) -> ForgePullRequest {
    ForgePullRequest(
      number: 1, title: "PR", state: state, additions: 0, deletions: 0, isDraft: false,
      reviewDecision: nil, mergeable: nil, mergeStateStatus: nil, updatedAt: nil, mergedAt: nil,
      url: "https://example.com/pull/1", headRefName: "feature", baseRefName: "main", commitsCount: 1,
      authorLogin: "me", statusCheckRollup: nil, mergeQueueEntry: nil
    )
  }

  private static func makeStore() -> (TestStoreOf<AppFeature>, Repository) {
    let repository = Repository(
      id: RepositoryID(rootURL.path(percentEncoded: false)),
      rootURL: rootURL,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [worktree])
    )
    let state = AppFeature.State(
      repositories: RepositoriesFeature.State(reconciledRepositories: [repository]),
      settings: SettingsFeature.State()
    )
    let store = TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.devCleanupClient = .testValue
      $0.date = .constant(Date(timeIntervalSince1970: 1_800_000_000))
    }
    store.exhaustivity = .off
    return (store, repository)
  }

  @Test(.dependencies) func aPullRequestTurningMergedStartsAScanOfThisMac() async {
    let (store, repository) = Self.makeStore()

    await store.send(
      .repositories(
        .repositoryPullRequestsLoaded(
          repositoryID: repository.id, pullRequestsByWorktreeID: [Self.worktree.id: Self.pullRequest(.open)])))
    await store.receive(\.devCleanup.pullRequestsObserved)
    #expect(store.state.devCleanup.pullRequestMerged == ["/tmp/repo/wt-feature": false])

    await store.send(
      .repositories(
        .repositoryPullRequestsLoaded(
          repositoryID: repository.id, pullRequestsByWorktreeID: [Self.worktree.id: Self.pullRequest(.merged)])))
    await store.receive(\.devCleanup.pullRequestsObserved)
    await store.receive(\.devCleanup.delegate.requestScan)
    await store.receive(\.devCleanup.scan)
    await store.receive(\.devCleanup.scanFinished)
  }

  @Test(.dependencies) func worktreeActivityChecksItsRepositoryForDirectMerges() async {
    let (store, _) = Self.makeStore()

    await store.send(.repositories(.worktreeInfoEvent(.filesChanged(worktreeID: Self.worktree.id))))
    await store.receive(\.devCleanup.repositoryActivity)
    #expect(store.state.devCleanup.lastActivityCheck.keys.sorted() == ["/tmp/repo"])
  }
}
