import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SidebarHotkeysAcrossMachinesTests {
  private let hostA = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!, name: "mini-1", username: "u", address: "a")
  private let hostB = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!, name: "mini-2", username: "u", address: "b")

  private func worktree(_ id: String, branch: String? = nil, busy: Bool = false) -> HostSnapshot.Worktree {
    let tabs =
      busy
      ? [
        HostSnapshot.Tab(
          id: "t-\(id)", title: "zsh", isFocused: false, surfaceID: id, zmxSession: nil,
          agents: [
            .init(kind: "claude", activity: "busy")
          ])
      ] : []
    var worktree = HostSnapshot.Worktree(
      id: id, name: branch ?? id, path: "/r/\(id)", isMain: false, isPinned: false, tabs: tabs)
    worktree.branch = branch
    return worktree
  }

  private func repository(_ id: String, _ worktrees: [HostSnapshot.Worktree]) -> HostSnapshot.Repository {
    HostSnapshot.Repository(
      id: id, name: id, rootPath: "/r/\(id)", workspaceID: nil, isGitRepository: true, color: nil, worktrees: worktrees)
  }

  private func snapshot(_ repositories: [HostSnapshot.Repository]) -> HostSnapshot {
    HostSnapshot(
      schemaVersion: 1, kageVersion: "2.1.0", machineName: "mini", zmxPath: "/z", cliPath: "/c",
      workspaces: [], repositories: repositories)
  }

  private func model(_ snapshots: [(RemoteKageHost, HostSnapshot)]) -> RemoteKageSidebarModel {
    var states: [RemoteKageHost.ID: RemoteKageFeature.HostState] = [:]
    for (host, snapshot) in snapshots {
      var state = RemoteKageFeature.HostState()
      state.lastSnapshot = snapshot
      states[host.id] = state
    }
    return RemoteKageSidebarModel.make(hosts: snapshots.map(\.0), hostStates: states)
  }

  private func remoteRows(
    _ model: RemoteKageSidebarModel,
    expansion: RemoteKageSidebarExpansion = RemoteKageSidebarExpansion(),
    nestByBranch: Bool = false
  ) -> [String] {
    SidebarHotkeyTargets.remoteRows(
      in: model,
      expansion: expansion,
      workspaceFilter: RemoteKageWorkspaceFilter(),
      activeFirst: true,
      nestByBranch: nestByBranch
    ).map(\.worktreeID)
  }

  @Test func numbersRunDownThisMacThenEachHostInShownOrder() {
    let model = model([
      (
        hostA,
        snapshot([
          repository("quiet", [worktree("a1")]),
          repository("busy", [worktree("a2", busy: true), worktree("a3"), worktree("a4", busy: true)]),
        ])
      ),
      (hostB, snapshot([repository("b", [worktree("b1", busy: true)])])),
    ])
    let local = [WorktreeID("/l/1"), WorktreeID("/l/2")]

    let targets = SidebarHotkeyTargets.targets(
      local: local,
      remote: SidebarHotkeyTargets.remoteRows(
        in: model, expansion: RemoteKageSidebarExpansion(), workspaceFilter: RemoteKageWorkspaceFilter(),
        activeFirst: true, nestByBranch: false))

    #expect(
      targets == [
        .local(local[0]), .local(local[1]),
        .remote(RemoteKageSelection(hostID: hostA.id, worktreeID: "a2")),
        .remote(RemoteKageSelection(hostID: hostA.id, worktreeID: "a4")),
        .remote(RemoteKageSelection(hostID: hostB.id, worktreeID: "b1")),
      ])
  }

  @Test func aCollapsedThisMacGivesItsRowsNoNumber() {
    var state = ActiveProjectsFixture.state([ActiveProjectsFixture.repository("alpha", branches: ["x"])])
    let row = WorktreeID("/tmp/alpha/x")
    state.sidebarItems[id: row]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)
    #expect(SidebarHotkeyTargets.localSlotIDs(structure, hasRemoteHosts: true, isThisMacExpanded: false).isEmpty)
    #expect(SidebarHotkeyTargets.localSlotIDs(structure, hasRemoteHosts: true, isThisMacExpanded: true) == [row])
    #expect(SidebarHotkeyTargets.localSlotIDs(structure, hasRemoteHosts: false, isThisMacExpanded: false) == [row])
  }

  @Test func aCollapsedHostAndACollapsedBranchGroupAreSkipped() {
    let model = model([
      (
        hostA,
        snapshot([
          repository(
            "r",
            [
              worktree("x1", branch: "feat/one", busy: true), worktree("x2", branch: "feat/two", busy: true),
              worktree("x3", branch: "main", busy: true),
            ])
        ])
      ),
      (hostB, snapshot([repository("b", [worktree("b1", busy: true)])])),
    ])
    var expansion = RemoteKageSidebarExpansion()
    expansion.setHost(hostB.id, expanded: false)
    #expect(remoteRows(model, expansion: expansion, nestByBranch: true).sorted() == ["x1", "x2", "x3"])

    let group = RemoteKageBranchNesting.rows(
      for: model.hosts[0].groups![0].repositories[0], nestByBranch: true, collapsed: []
    ).compactMap { row -> RemoteKageBranchNesting.Group? in
      if case .group(let group) = row { return group }
      return nil
    }.first!
    expansion.setBranchGroup(host: hostA.id, repository: "r", group.key, expanded: false)

    #expect(remoteRows(model, expansion: expansion, nestByBranch: true) == ["x3"])
  }

  @Test func onlyAsManyRowsAsThereAreShortcutsGetOne() {
    let model = model([(hostA, snapshot([repository("r", (1...20).map { worktree("w\($0)", busy: true) })]))])
    let targets = SidebarHotkeyTargets.targets(
      local: [WorktreeID("/l/1")],
      remote: SidebarHotkeyTargets.remoteRows(
        in: model, expansion: RemoteKageSidebarExpansion(), workspaceFilter: RemoteKageWorkspaceFilter(),
        activeFirst: true, nestByBranch: false))
    #expect(targets.count == AppShortcuts.worktreeSelection.count)
    #expect(
      SidebarHotkeyTargets.remoteSlots(
        SidebarHotkeyTargets.remoteRows(
          in: model, expansion: RemoteKageSidebarExpansion(), workspaceFilter: RemoteKageWorkspaceFilter(),
          activeFirst: true, nestByBranch: false), firstSlot: 1)[
          RemoteKageSelection(hostID: hostA.id, worktreeID: "w1")] == 1)
  }

  @Test func pressingARemoteRowsShortcutSelectsIt() async {
    var state = AppFeature.State()
    state.remoteKage.$file.withLock { $0.hosts = [hostA] }
    var hostState = RemoteKageFeature.HostState()
    hostState.lastSnapshot = snapshot([repository("r", [worktree("r1", busy: true)])])
    state.remoteKage.hostStates[hostA.id] = hostState
    let store = TestStore(initialState: state) {
      SidebarHotkeySlotDispatch()
    }

    let expected = SidebarSelection.remoteKage(RemoteKageSelection(hostID: hostA.id, worktreeID: "r1"))
    await store.send(.sidebarHotkeySlotPressed(0))
    await store.receive { action in
      guard case .repositories(.selectionChanged(let selections, _)) = action else { return false }
      return selections == [expected]
    }
  }

  @Test func numberingFollowsTheHostsChosenWorkspace() {
    var inWorkspace = repository("in", [worktree("w1", busy: true)])
    inWorkspace.workspaceID = "ws"
    var host = snapshot([repository("out", [worktree("o1", busy: true)]), inWorkspace])
    host.workspaces = [HostSnapshot.Workspace(id: "ws", name: "WS")]
    let model = model([(hostA, host)])
    var filter = RemoteKageWorkspaceFilter()
    filter.setWorkspace("ws", for: hostA.id)

    let rows = SidebarHotkeyTargets.remoteRows(
      in: model, expansion: RemoteKageSidebarExpansion(), workspaceFilter: filter,
      activeFirst: true, nestByBranch: false
    ).map(\.worktreeID)

    #expect(rows == ["w1"])
  }

  @Test func pressingALocalRowsShortcutSelectsIt() async {
    var state = AppFeature.State()
    var repositories = ActiveProjectsFixture.state([ActiveProjectsFixture.repository("alpha", branches: ["x"])])
    let first = WorktreeID("/tmp/alpha/x")
    repositories.sidebarItems[id: first]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      repositories.recomputeSidebarStructureIfChanged()
    }
    state.repositories = repositories
    let store = TestStore(initialState: state) { SidebarHotkeySlotDispatch() }

    await store.send(.sidebarHotkeySlotPressed(0))

    await store.receive { action in
      guard case .repositories(.selectWorktree(let id, let focus)) = action else { return false }
      return id == first && focus
    }
  }
}
