import Foundation
import IdentifiedCollections
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct HostSnapshotBellPRTests {
  // MARK: - Fixtures

  private let root = URL(fileURLWithPath: "/tmp/bell")

  private func makeRepository() -> Repository {
    let main = Worktree(
      id: WorktreeID("/tmp/bell"), name: "main", detail: "", workingDirectory: root, repositoryRootURL: root)
    return Repository(
      id: RepositoryID("/tmp/bell"),
      rootURL: root,
      name: "bell",
      worktrees: IdentifiedArray(uniqueElements: [main]),
      isGitRepository: true
    )
  }

  private func tab(_ id: UUID = UUID(), surface: UUID = UUID()) -> HostSnapshotBuilder.TabInput {
    .init(
      id: id, title: "zsh", isFocused: false, surfaceID: surface, isTerminal: true, usesZmx: true,
      workingDirectory: nil)
  }

  private func notification(
    _ id: UUID = UUID(),
    surface: UUID = UUID(),
    body: String = "body",
    at seconds: Double = 0,
    isRead: Bool = false
  ) -> WorktreeTerminalNotification {
    WorktreeTerminalNotification(
      id: id, surfaceID: surface, title: "title", body: body,
      createdAt: Date(timeIntervalSince1970: seconds), isRead: isRead)
  }

  private func worktree(
    notifications: HostSnapshotBuilder.NotificationsInput? = nil,
    pullRequest: ForgePullRequest? = nil,
    tabs: [HostSnapshotBuilder.TabInput] = []
  ) throws -> HostSnapshot.Worktree {
    let repository = makeRepository()
    let id = repository.worktrees[0].id
    var inputs = HostSnapshotBuilder.Inputs(
      repositories: [repository],
      sidebar: SidebarState(),
      tabsByWorktree: [id: tabs],
      agents: [],
      zmxPath: nil,
      cliPath: nil,
      kageVersion: "1.0.0",
      machineName: "Mini"
    )
    if let notifications { inputs.notificationsByWorktree[id] = notifications }
    if let pullRequest { inputs.pullRequestsByWorktree[id] = pullRequest }
    let snapshot = HostSnapshotBuilder.build(inputs)
    return try #require(snapshot.repositories.first?.worktrees.first)
  }

  private func pullRequest(
    state: PullRequestState = .open,
    checks: ForgePullRequestStatusCheckRollup? = nil,
    sigil: String = "#"
  ) -> ForgePullRequest {
    ForgePullRequest(
      number: 7, title: "Add bell", state: state, additions: 3, deletions: 1, isDraft: true,
      reviewDecision: "APPROVED", mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", updatedAt: nil,
      mergedAt: nil, url: "https://example.com/pr/7", headRefName: "feat", baseRefName: "main",
      commitsCount: 2, authorLogin: "ahmet", statusCheckRollup: checks, mergeQueueEntry: nil,
      numberSigil: sigil)
  }

  // MARK: - Notifications

  @Test func countComesFromTheInputAndIsZeroWithoutOne() throws {
    let counted = try worktree(notifications: .init(unreadCount: 14, notifications: []))
    #expect(counted.unreadNotificationCount == 14)
    #expect(counted.notifications == [])
    let none = try worktree()
    #expect(none.unreadNotificationCount == 0)
    #expect(none.notifications == [])
    #expect(none.pullRequest == nil)
  }

  @Test func notificationsAreUnreadOnlyNewestFirst() throws {
    let old = notification(at: 10)
    let new = notification(at: 30)
    let read = notification(at: 20, isRead: true)
    let result = try worktree(notifications: .init(unreadCount: 2, notifications: [old, read, new]))
    #expect(result.notifications?.map(\.id) == [new.id.uuidString, old.id.uuidString])
    #expect(result.notifications?.first?.createdAt == 30)
    #expect(result.notifications?.first?.isRead == false)
  }

  @Test func notificationsAreCappedAtThePerWorktreeLimit() throws {
    let all = (0..<15).map { notification(at: Double($0)) }
    let result = try worktree(notifications: .init(unreadCount: 15, notifications: all))
    let ids = try #require(result.notifications).map(\.id)
    #expect(ids.count == HostSnapshot.Notification.perWorktreeLimit)
    #expect(ids.first == all[14].id.uuidString)
    #expect(ids.last == all[5].id.uuidString)
  }

  @Test func longBodiesAreCutToTheLimitEndingInAnEllipsis() throws {
    let limit = HostSnapshot.Notification.bodyLimit
    let long = notification(body: String(repeating: "a", count: limit + 50))
    let exact = notification(body: String(repeating: "b", count: limit))
    let result = try worktree(notifications: .init(unreadCount: 2, notifications: [long, exact]))
    let bodies = Dictionary(uniqueKeysWithValues: try #require(result.notifications).map { ($0.id, $0.body) })
    let cut = try #require(bodies[long.id.uuidString])
    #expect(cut.count == limit)
    #expect(cut.hasSuffix("…"))
    #expect(bodies[exact.id.uuidString] == String(repeating: "b", count: limit))
  }

  @Test func tabIDMapsFromTheSurfaceAndIsNilForANonTabSurface() throws {
    let surface = UUID()
    let tabID = UUID()
    let inTab = notification(surface: surface, at: 2)
    let orphan = notification(surface: UUID(), at: 1)
    let result = try worktree(
      notifications: .init(unreadCount: 2, notifications: [inTab, orphan]),
      tabs: [tab(tabID, surface: surface), tab()]
    )
    #expect(result.notifications?.map(\.tabID) == [tabID.uuidString, nil])
  }

  // MARK: - Pull requests

  @Test func pullRequestFieldsAreMapped() throws {
    let rollup = ForgePullRequestStatusCheckRollup(checks: [
      ForgePullRequestStatusCheck(name: "build", detailsUrl: "u", status: "COMPLETED", conclusion: "SUCCESS")
    ])
    let result = try #require(
      try worktree(pullRequest: pullRequest(state: .merged, checks: rollup, sigil: "!")).pullRequest)
    #expect(result.number == 7)
    #expect(result.numberSigil == "!")
    #expect(result.state == "MERGED")
    #expect(result.isDraft)
    #expect(result.url == "https://example.com/pr/7")
    #expect(result.additions == 3 && result.deletions == 1)
    #expect(result.headRefName == "feat" && result.baseRefName == "main")
    #expect(result.authorLogin == "ahmet")
    #expect(result.commitsCount == 2)
    #expect(result.reviewDecision == "APPROVED")
    #expect(
      result.checks == [.init(name: "build", detailsUrl: "u", status: "COMPLETED", conclusion: "SUCCESS", state: nil)])
  }

  @Test func checksAreCappedAndNilRollupGivesNilChecks() throws {
    let many = (0..<40).map { ForgePullRequestStatusCheck(name: "c\($0)") }
    let capped = try #require(
      try worktree(pullRequest: pullRequest(checks: .init(checks: many))).pullRequest)
    #expect(capped.checks?.count == HostSnapshot.PullRequest.checkLimit)
    #expect(capped.checks?.first?.name == "c0")
    let none = try #require(try worktree(pullRequest: pullRequest(checks: nil)).pullRequest)
    #expect(none.checks == nil)
  }

  @Test func unknownStateKeepsItsRawValue() throws {
    let result = try #require(try worktree(pullRequest: pullRequest(state: .unknown("WEIRD"))).pullRequest)
    #expect(result.state == "WEIRD")
  }

  // MARK: - Wire

  @Test func newFieldsRoundTripThroughJSON() throws {
    let repository = makeRepository()
    let id = repository.worktrees[0].id
    var inputs = HostSnapshotBuilder.Inputs(
      repositories: [repository], sidebar: SidebarState(), tabsByWorktree: [:], agents: [],
      zmxPath: nil, cliPath: nil, kageVersion: "1.0.0", machineName: "Mini")
    inputs.notificationsByWorktree[id] = .init(unreadCount: 1, notifications: [notification(at: 5)])
    inputs.pullRequestsByWorktree[id] = pullRequest(checks: .init(checks: [.init(name: "x")]))
    let snapshot = HostSnapshotBuilder.build(inputs)
    let json = try HostSnapshotBuilder.encodeJSON(snapshot)
    let decoded = try JSONDecoder().decode(HostSnapshot.self, from: Data(json.utf8))
    #expect(decoded == snapshot)
    #expect(decoded.repositories.first?.worktrees.first?.pullRequest?.number == 7)
  }

  @Test func oldHostJSONDecodesTheNewFieldsAsNil() throws {
    let json = """
      {"schemaVersion":1,"kageVersion":"1.3.2","machineName":"M","workspaces":[],"repositories":[
      {"id":"/r","name":"r","rootPath":"/r","isGitRepository":true,"worktrees":[
      {"id":"/r","name":"main","path":"/r","isMain":true,"isPinned":false,"tabs":[]}]}]}
      """
    let decoded = try JSONDecoder().decode(HostSnapshot.self, from: Data(json.utf8))
    let worktree = try #require(decoded.repositories.first?.worktrees.first)
    #expect(worktree.unreadNotificationCount == nil)
    #expect(worktree.notifications == nil)
    #expect(worktree.pullRequest == nil)
  }
}
