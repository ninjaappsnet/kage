import ComposableArchitecture
import Sharing
import SwiftUI

/// Opens whatever machine, host workspace and branch group holds a row the sidebar
/// is asked to show: any selection change (hotkey, notification click,
/// palette, remote click-through) and every reveal request. Lives on the
/// sidebar `List` as one appended modifier so `SidebarListView` stays free
/// of the accordion bookkeeping. Does nothing without remote hosts, when
/// there are no groups to open.
struct SidebarMachineGroupsReveal: ViewModifier {
  let selection: SidebarSelection?
  let pendingRevealID: Int?
  @Environment(\.remoteKageStore) private var remoteKageStore
  @Shared(.sidebarThisMacExpanded) private var isThisMacExpanded: Bool
  @Shared(.remoteKageSidebarExpansion) private var expansion: RemoteKageSidebarExpansion
  @Shared(.remoteKageWorkspaceFilter) private var workspaceFilter: RemoteKageWorkspaceFilter

  func body(content: Content) -> some View {
    content
      .onChange(of: selection) { _, newSelection in
        reveal(newSelection)
      }
      .onChange(of: pendingRevealID) { _, newID in
        guard newID != nil else { return }
        revealThisMac()
      }
  }

  private var hasGroups: Bool {
    remoteKageStore.map { SidebarMachineGroups.showsGroupHeaders(hostCount: $0.hosts.count) } ?? false
  }

  private func revealThisMac() {
    guard hasGroups, !isThisMacExpanded else { return }
    $isThisMacExpanded.withLock { $0 = true }
  }

  private func reveal(_ selection: SidebarSelection?) {
    guard hasGroups, let remoteKageStore else { return }
    if SidebarMachineGroup.containing(selection) == .thisMac {
      revealThisMac()
      return
    }
    guard let selected = selection?.remoteKageSelection else { return }
    let model = RemoteKageSidebarModel.make(hosts: remoteKageStore.hosts, hostStates: remoteKageStore.hostStates)
    guard let target = model.revealTarget(for: selected) else { return }
    let revealed = expansion.revealing(target)
    if revealed != expansion { $expansion.withLock { $0 = revealed } }
    let filtered = workspaceFilter.revealing(host: target.hostID, group: target.groupID)
    if filtered != workspaceFilter { $workspaceFilter.withLock { $0 = filtered } }
  }
}
