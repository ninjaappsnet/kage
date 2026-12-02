import AppKit
import ComposableArchitecture
import Sharing
import SupacodeSettingsShared

/// What a worktree shortcut (Select Worktree N) selects: a row on This Mac or
/// on a remote host.
enum SidebarHotkeyTarget: Hashable, Sendable {
  case local(Worktree.ID)
  case remote(RemoteKageSelection)
}

/// The worktree shortcuts number the active rows the sidebar shows, top to
/// bottom: This Mac first, then each host. Quiet rows and rows inside a
/// collapsed machine, project or branch group get none.
enum SidebarHotkeyTargets {
  static var slotCount: Int { AppShortcuts.worktreeSelection.count }

  static func localSlotIDs(_ structure: SidebarStructure, hasRemoteHosts: Bool, isThisMacExpanded: Bool) -> [Worktree
    .ID]
  {
    SidebarMachineGroups.visibleLocalSections(
      structure.hotkeySlots.map(\.id).filter(structure.activeRowIDs.contains),
      hasRemoteHosts: hasRemoteHosts,
      isThisMacExpanded: isThisMacExpanded)
  }

  static func remoteRows(
    in model: RemoteKageSidebarModel,
    expansion: RemoteKageSidebarExpansion,
    workspaceFilter: RemoteKageWorkspaceFilter,
    activeFirst: Bool,
    nestByBranch: Bool
  ) -> [RemoteKageSelection] {
    var rows: [RemoteKageSelection] = []
    for host in model.hosts where expansion.isHostExpanded(host.id) {
      let repositories = RemoteKageSidebarModel.visibleRepositories(
        in: host.groups ?? [], workspaceID: workspaceFilter.workspaceID(for: host.id), activeFirst: activeFirst)
      for repository in repositories {
        switch repository.layout {
        case .folderRow(let worktree) where worktree.isActive:
          rows.append(worktree.selection)
        case .folderRow:
          continue
        case .section:
          let nested = RemoteKageBranchNesting.rows(
            for: repository,
            nestByBranch: nestByBranch,
            collapsed: expansion.collapsedBranchGroups(host: host.id, repository: repository.id)
          )
          for row in nested {
            if case .worktree(let worktree, _, _) = row, worktree.isActive { rows.append(worktree.selection) }
          }
        }
      }
    }
    return rows
  }

  static func targets(local: [Worktree.ID], remote: [RemoteKageSelection]) -> [SidebarHotkeyTarget] {
    Array((local.map(SidebarHotkeyTarget.local) + remote.map(SidebarHotkeyTarget.remote)).prefix(slotCount))
  }

  /// The slot of each remote row, after the local rows took theirs.
  static func remoteSlots(_ remote: [RemoteKageSelection], firstSlot: Int) -> [RemoteKageSelection: Int] {
    var slots: [RemoteKageSelection: Int] = [:]
    for (offset, selection) in remote.prefix(max(0, slotCount - firstSlot)).enumerated() {
      slots[selection] = firstSlot + offset
    }
    return slots
  }
}

/// Resolves a pressed worktree shortcut at press time, so the menu never
/// rebuilds as hosts poll.
struct SidebarHotkeySlotDispatch: Reducer {
  typealias State = AppFeature.State
  typealias Action = AppFeature.Action

  func reduce(into state: inout State, action: Action) -> Effect<Action> {
    guard case .sidebarHotkeySlotPressed(let index) = action else { return .none }
    let targets = state.sidebarHotkeyTargets()
    guard targets.indices.contains(index) else {
      return .run { _ in await MainActor.run { NSSound.beep() } }
    }
    switch targets[index] {
    case .local(let id):
      return .send(.repositories(.selectWorktree(id, focusTerminal: true)))
    case .remote(let selection):
      return .send(.repositories(.selectionChanged([.remoteKage(selection)], focusTerminal: true)))
    }
  }
}

extension AppFeature.State {
  func sidebarHotkeyTargets() -> [SidebarHotkeyTarget] {
    @Shared(.sidebarThisMacExpanded) var isThisMacExpanded
    @Shared(.remoteKageSidebarExpansion) var expansion
    @Shared(.remoteKageWorkspaceFilter) var workspaceFilter
    @Shared(.sidebarActiveProjectsFirst) var activeProjectsFirst
    @Shared(.sidebarNestWorktreesByBranch) var nestByBranch
    let local = SidebarHotkeyTargets.localSlotIDs(
      repositories.sidebarStructure,
      hasRemoteHosts: SidebarMachineGroups.showsGroupHeaders(hostCount: remoteKage.hosts.count),
      isThisMacExpanded: isThisMacExpanded
    )
    let model = RemoteKageSidebarModel.make(
      hosts: remoteKage.hosts, hostStates: remoteKage.hostStates, notificationReads: remoteKage.notificationReads)
    let remote = SidebarHotkeyTargets.remoteRows(
      in: model,
      expansion: expansion,
      workspaceFilter: workspaceFilter,
      activeFirst: activeProjectsFirst,
      nestByBranch: nestByBranch
    )
    return SidebarHotkeyTargets.targets(local: local, remote: remote)
  }
}
