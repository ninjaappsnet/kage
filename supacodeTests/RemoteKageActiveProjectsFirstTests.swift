import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct RemoteKageActiveProjectsFirstTests {
  private let hostID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!

  private func tab(_ id: String, agents: [HostSnapshot.Agent] = []) -> HostSnapshot.Tab {
    HostSnapshot.Tab(id: id, title: "zsh", isFocused: false, surfaceID: id, zmxSession: nil, agents: agents)
  }

  private func worktree(
    _ id: String,
    isMain: Bool = false,
    tabs: [HostSnapshot.Tab] = [],
    unread: Int? = nil
  ) -> HostSnapshot.Worktree {
    var worktree = HostSnapshot.Worktree(
      id: id, name: id, path: "/r/\(id)", isMain: isMain, isPinned: false, tabs: tabs)
    worktree.unreadNotificationCount = unread
    return worktree
  }

  private func repository(
    _ id: String,
    workspaceID: String? = nil,
    worktrees: [HostSnapshot.Worktree]? = nil
  ) -> HostSnapshot.Repository {
    HostSnapshot.Repository(
      id: id,
      name: id,
      rootPath: "/r/\(id)",
      workspaceID: workspaceID,
      isGitRepository: true,
      color: nil,
      worktrees: worktrees ?? [worktree("\(id)-main", isMain: true)]
    )
  }

  private func visible(
    _ repositories: [HostSnapshot.Repository],
    workspaces: [HostSnapshot.Workspace] = [],
    workspaceID: String? = nil,
    activeFirst: Bool = true
  ) -> [RemoteKageSidebarModel.Repository] {
    let snapshot = HostSnapshot(
      schemaVersion: 1, kageVersion: "2.1.0", machineName: "mini", zmxPath: "/z", cliPath: "/c",
      workspaces: workspaces, repositories: repositories)
    let groups = RemoteKageSidebarModel.groups(for: snapshot, hostID: hostID)
    return RemoteKageSidebarModel.visibleRepositories(in: groups, workspaceID: workspaceID, activeFirst: activeFirst)
  }

  private func agent(_ kind: String, _ activity: String) -> HostSnapshot.Agent {
    HostSnapshot.Agent(kind: kind, activity: activity)
  }

  @Test func aRepositoryWithAnAgentIsListedWholeOnTop() {
    let repos = visible([
      repository("alpha"),
      repository(
        "bravo",
        worktrees: [
          worktree("bravo-main", isMain: true),
          worktree("bravo-feat", tabs: [tab("t", agents: [agent("claude", "idle")])]),
        ]
      ),
      repository("charlie"),
    ])

    #expect(repos.map(\.id) == ["bravo", "alpha", "charlie"])
    #expect(repos.first?.worktrees.map(\.selection.worktreeID) == ["bravo-main", "bravo-feat"])
  }

  @Test func everyKindOfRemoteActivityCounts() {
    let repos = visible([
      repository("quiet"),
      repository("codex", worktrees: [worktree("c", tabs: [tab("t", agents: [agent("codex", "busy")])])]),
      repository("waiting", worktrees: [worktree("w", tabs: [tab("t", agents: [agent("claude", "awaitingInput")])])]),
      repository("errored", worktrees: [worktree("e", tabs: [tab("t", agents: [agent("claude", "error")])])]),
      repository("newer", worktrees: [worktree("n", tabs: [tab("t", agents: [agent("future-agent", "busy")])])]),
      repository("unread", worktrees: [worktree("u", unread: 2)]),
      repository("tabsOnly", worktrees: [worktree("s", tabs: [tab("t")])]),
    ])

    #expect(repos.map(\.id) == ["codex", "waiting", "errored", "newer", "unread", "quiet", "tabsOnly"])
  }

  @Test func allProjectsLiftsAcrossWorkspacesAndKeepsHostOrder() {
    let workspaces: [HostSnapshot.Workspace] = [.init(id: "w1", name: "Work"), .init(id: "w2", name: "Side")]
    let busy = [tab("t", agents: [agent("claude", "busy")])]
    let repos = visible(
      [
        repository("a", workspaceID: "w1"),
        repository("b", workspaceID: "w1", worktrees: [worktree("b1", tabs: busy)]),
        repository("c", workspaceID: "w2"),
        repository("d", workspaceID: "w2", worktrees: [worktree("d1", tabs: busy)]),
      ],
      workspaces: workspaces
    )

    #expect(repos.map(\.id) == ["b", "d", "a", "c"])
  }

  @Test func aChosenWorkspaceLiftsItsOwnActiveRepositories() {
    let workspaces: [HostSnapshot.Workspace] = [.init(id: "w1", name: "Work"), .init(id: "w2", name: "Side")]
    let busy = [tab("t", agents: [agent("claude", "busy")])]
    let repos = visible(
      [
        repository("a", workspaceID: "w1"),
        repository("b", workspaceID: "w1", worktrees: [worktree("b1", tabs: busy)]),
        repository("d", workspaceID: "w2", worktrees: [worktree("d1", tabs: busy)]),
      ],
      workspaces: workspaces,
      workspaceID: "w1"
    )

    #expect(repos.map(\.id) == ["b", "a"])
  }

  @Test func turnedOffTheHostOrderIsKept() {
    let repos = visible(
      [
        repository("alpha"),
        repository("bravo", worktrees: [worktree("b", tabs: [tab("t", agents: [agent("claude", "busy")])])]),
      ],
      activeFirst: false
    )

    #expect(repos.map(\.id) == ["alpha", "bravo"])
  }
}
