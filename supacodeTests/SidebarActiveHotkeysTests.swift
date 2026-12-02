import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SidebarActiveHotkeysTests {
  private typealias Fixture = ActiveProjectsFixture

  private let host = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!, name: "mini-1", username: "u", address: "a")

  private func busy(_ id: Worktree.ID, in state: inout RepositoriesFeature.State) {
    state.sidebarItems[id: id]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
  }

  private func localSlots(_ structure: SidebarStructure) -> [Worktree.ID] {
    SidebarHotkeyTargets.localSlotIDs(structure, hasRemoteHosts: false, isThisMacExpanded: true)
  }

  private func display(_ slot: Int) -> String {
    AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: slot, overrides: [:])!
  }

  private func remoteWorktree(
    _ id: String, agent: String? = nil, kind: String? = nil, unread: Int? = nil
  ) -> HostSnapshot.Worktree {
    let activity = agent ?? kind.map { _ in "busy" }
    let tabs =
      activity.map { activity in
        [
          HostSnapshot.Tab(
            id: "t-\(id)", title: "zsh", isFocused: false, surfaceID: id, zmxSession: nil,
            agents: [.init(kind: kind ?? "claude", activity: activity)])
        ]
      } ?? []
    var worktree = HostSnapshot.Worktree(
      id: id, name: id, path: "/r/\(id)", isMain: false, isPinned: false, tabs: tabs)
    worktree.unreadNotificationCount = unread
    return worktree
  }

  private func remoteModel(_ repositories: [HostSnapshot.Repository]) -> RemoteKageSidebarModel {
    var state = RemoteKageFeature.HostState()
    state.lastSnapshot = HostSnapshot(
      schemaVersion: 1, kageVersion: "2.2.0", machineName: "mini", zmxPath: "/z", cliPath: "/c",
      workspaces: [], repositories: repositories)
    return RemoteKageSidebarModel.make(hosts: [host], hostStates: [host.id: state])
  }

  private func remoteRepository(_ id: String, _ worktrees: [HostSnapshot.Worktree]) -> HostSnapshot.Repository {
    HostSnapshot.Repository(
      id: id, name: id, rootPath: "/r/\(id)", workspaceID: nil, isGitRepository: true, color: nil,
      worktrees: worktrees)
  }

  private func remoteRows(_ model: RemoteKageSidebarModel) -> [String] {
    SidebarHotkeyTargets.remoteRows(
      in: model, expansion: RemoteKageSidebarExpansion(), workspaceFilter: RemoteKageWorkspaceFilter(),
      activeFirst: true, nestByBranch: false
    ).map(\.worktreeID)
  }

  @Test func aQuietWorktreeInAnActiveProjectGetsNoShortcut() {
    let alpha = Fixture.repository("alpha", branches: ["x", "y"])
    var state = Fixture.state([alpha])
    let activeRow = WorktreeID("/tmp/alpha/y")
    busy(activeRow, in: &state)

    let slots = localSlots(
      state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true))

    #expect(slots == [activeRow])
  }

  @Test func onlyActiveRowsShowAHintAndTheyNumberFromOne() {
    let alpha = Fixture.repository("alpha", branches: ["x", "y"])
    var state = Fixture.state([alpha])
    let activeRow = WorktreeID("/tmp/alpha/y")
    busy(activeRow, in: &state)
    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)

    let local = SidebarShortcutHints.local(
      structure: structure, hasRemoteHosts: false, isThisMacExpanded: true, overrides: [:])

    #expect(local.hints == [activeRow: display(0)])
    #expect(local.slotCount == 1)
  }

  @Test func aMissingRowGetsNoShortcut() {
    let root = URL(fileURLWithPath: "/tmp/alpha")
    let main = Worktree(
      id: WorktreeID(root.path(percentEncoded: false)), name: "main", detail: "", workingDirectory: root,
      repositoryRootURL: root)
    let gone = Worktree(
      id: WorktreeID("/tmp/alpha/gone"), name: "gone", detail: "",
      workingDirectory: URL(fileURLWithPath: "/tmp/alpha/gone"), repositoryRootURL: root, isMissing: true)
    let repository = Repository(
      id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: "alpha",
      worktrees: IdentifiedArray(uniqueElements: [main, gone]))
    var state = Fixture.state([repository])
    busy(gone.id, in: &state)
    busy(main.id, in: &state)

    let slots = localSlots(
      state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true))

    #expect(slots == [main.id])
  }

  @Test func severalActiveLocalRowsKeepTheShownOrderAcrossProjects() {
    let alpha = Fixture.repository("alpha", branches: ["a", "b", "c", "d"])
    let bravo = Fixture.repository("bravo", branches: ["e", "f"])
    var state = Fixture.state([alpha, bravo])
    let active = ["/tmp/alpha/a", "/tmp/alpha/c", "/tmp/alpha/d", "/tmp/bravo/e", "/tmp/bravo/f"].map(WorktreeID.init)
    for id in active { busy(id, in: &state) }
    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true)

    #expect(localSlots(structure) == structure.hotkeySlots.map(\.id).filter(active.contains))
    #expect(localSlots(structure) == active)
  }

  @Test func everyKindOfLocalActivityEarnsAShortcutAndAQuietProjectNone() {
    let quiet = Fixture.repository("aquiet", branches: ["q"])
    let unread = Fixture.repository("bunread", branches: ["u"])
    let script = Fixture.repository("cscript", branches: ["s"])
    let waiting = Fixture.repository("dwaiting", branches: ["w"])
    var state = Fixture.state([quiet, unread, script, waiting])
    state.sidebarItems[id: WorktreeID("/tmp/bunread/u")]?.hasUnseenNotifications = true
    state.sidebarItems[id: WorktreeID("/tmp/cscript/s")]?.runningScripts.append(.init(id: UUID(), tint: .blue))
    state.sidebarItems[id: WorktreeID("/tmp/dwaiting/w")]?.agentSnapshot.agents = [
      .init(agent: .claude, activity: .awaitingInput)
    ]

    let slots = localSlots(
      state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true))

    #expect(
      Set(slots) == [WorktreeID("/tmp/bunread/u"), WorktreeID("/tmp/cscript/s"), WorktreeID("/tmp/dwaiting/w")])
  }

  @Test func archivedAndClosingRowsGetNoShortcut() {
    let alpha = Fixture.repository("alpha", branches: ["old", "going", "live"])
    var state = Fixture.state([alpha])
    for branch in ["old", "going", "live"] { busy(WorktreeID("/tmp/alpha/\(branch)"), in: &state) }
    Fixture.archive(WorktreeID("/tmp/alpha/old"), in: alpha.id, state: &state)
    state.sidebarItems[id: WorktreeID("/tmp/alpha/going")]?.lifecycle = .archiving

    let slots = localSlots(
      state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: true))

    #expect(slots == [WorktreeID("/tmp/alpha/live")])
  }

  @Test func onlyActiveRemoteRowsGetAShortcut() {
    let model = remoteModel([
      remoteRepository("quiet", [remoteWorktree("q1")]),
      remoteRepository(
        "mixed",
        [
          remoteWorktree("busy", agent: "busy"), remoteWorktree("idle", agent: "idle"), remoteWorktree("calm"),
          remoteWorktree("waiting", agent: "awaitingInput"), remoteWorktree("unread", unread: 2),
          remoteWorktree("read", unread: 0),
        ]),
    ])

    #expect(remoteRows(model) == ["busy", "idle", "waiting", "unread"])
  }

  @Test func aRemoteAgentOfAnUnknownKindEarnsAShortcut() {
    let model = remoteModel([
      remoteRepository("r", [remoteWorktree("calm"), remoteWorktree("newer", kind: "future-agent")])
    ])

    #expect(remoteRows(model) == ["newer"])
  }

  @Test func aQuietRemoteFolderGetsNoShortcutAndAnActiveOneDoes() {
    var quiet = remoteRepository("quiet-folder", [remoteWorktree("qf")])
    quiet.isGitRepository = false
    var busyFolder = remoteRepository("busy-folder", [remoteWorktree("bf", agent: "busy")])
    busyFolder.isGitRepository = false
    let model = remoteModel([quiet, busyFolder])

    #expect(remoteRows(model) == ["bf"])
  }

  @Test func activeRowsAreNumberedThisMacFirstThenTheHostUpToNine() {
    let alpha = Fixture.repository("alpha", branches: ["x", "y"])
    var repositories = Fixture.state([alpha])
    let activeRow = WorktreeID("/tmp/alpha/y")
    busy(activeRow, in: &repositories)
    var appState = AppFeature.State()
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      repositories.recomputeSidebarStructureIfChanged()
    }
    appState.repositories = repositories
    appState.remoteKage.$file.withLock { $0.hosts = [host] }
    var hostState = RemoteKageFeature.HostState()
    hostState.lastSnapshot = HostSnapshot(
      schemaVersion: 1, kageVersion: "2.2.0", machineName: "mini", zmxPath: "/z", cliPath: "/c", workspaces: [],
      repositories: [
        remoteRepository("r", [remoteWorktree("calm")] + (1...12).map { remoteWorktree("w\($0)", agent: "busy") })
      ])
    appState.remoteKage.hostStates[host.id] = hostState

    let targets = withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      appState.sidebarHotkeyTargets()
    }

    #expect(targets.count == AppShortcuts.worktreeSelection.count)
    #expect(targets.first == .local(activeRow))
    #expect(targets.dropFirst().allSatisfy { if case .remote = $0 { true } else { false } })
    #expect(!targets.contains(.remote(RemoteKageSelection(hostID: host.id, worktreeID: "calm"))))
  }

  @Test func withNothingActiveNoRowIsNumberedAndAShortcutSelectsNothing() async {
    var repositories = Fixture.state([Fixture.repository("alpha", branches: ["x"])])
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      repositories.recomputeSidebarStructureIfChanged()
    }
    #expect(localSlots(repositories.sidebarStructure).isEmpty)
    #expect(SidebarShortcutHints.local(slotIDs: localSlots(repositories.sidebarStructure), overrides: [:]).isEmpty)

    var state = AppFeature.State()
    state.repositories = repositories
    let store = TestStore(initialState: state) { SidebarHotkeySlotDispatch() }

    await store.send(.sidebarHotkeySlotPressed(0))
  }

  @Test func withActiveProjectsFirstOffAQuietPinnedRowGetsNoShortcutAndAnActiveOneGetsOne() {
    let alpha = Fixture.repository("alpha", branches: ["pinned", "busy"])
    var state = Fixture.state([alpha])
    let pinned = WorktreeID("/tmp/alpha/pinned")
    let busyRow = WorktreeID("/tmp/alpha/busy")
    Fixture.pin(pinned, in: alpha.id, state: &state)
    busy(busyRow, in: &state)

    let structure = state.computeSidebarStructure(groupPinned: true, groupActive: true, activeProjectsFirst: false)

    #expect(structure.hoistedRowIDs.contains(pinned))
    #expect(localSlots(structure) == [busyRow])
  }

  @Test func switchingWorkspaceSelectsTheTopRowEvenWhenALowerRowIsActive() async {
    let alpha = Fixture.repository("alpha")
    let bravo = Fixture.repository("bravo", branches: ["feat"])
    var initial = Fixture.state([alpha, bravo])
    initial.$sidebar.withLock {
      $0.addWorkspace(.init(id: "ws-1", name: "One"))
      $0.addWorkspace(.init(id: "ws-2", name: "Two"))
      $0.setWorkspace("ws-1", for: alpha.id)
      $0.setWorkspace("ws-2", for: bravo.id)
      $0.activeWorkspaceID = "ws-1"
    }
    busy(WorktreeID("/tmp/bravo/feat"), in: &initial)
    initial.selection = .worktree(WorktreeID("/tmp/alpha"))
    let store = withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      TestStore(initialState: initial) { RepositoriesFeature() }
    }
    store.exhaustivity = .off

    await store.send(.setActiveWorkspace("ws-2"))
    await store.receive(\.selectWorktree)

    #expect(store.state.selectedWorktreeID == WorktreeID("/tmp/bravo"))
  }
}
