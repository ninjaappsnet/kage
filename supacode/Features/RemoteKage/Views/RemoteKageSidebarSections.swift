import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// One block per remote Kage host, appended after the local sections inside
/// the sidebar's `List`, laid out exactly like This Mac: the machine heading
/// (`SidebarMachineHeading`, with the host's workspace picker), then one
/// `Section` per project under the same `RepoSectionHeaderView` a local
/// repository uses, one row per worktree. Open / closed state and the chosen
/// workspace persist (`RemoteKageSidebarExpansion`, `RemoteKageWorkspaceFilter`)
/// and never enter `SidebarStructure`. Reads only `RemoteKageFeature` state,
/// through the pure `RemoteKageSidebarModel`, so a poll tick never invalidates
/// a local row. Worktree rows tag `SidebarSelection.remoteKage` and share the
/// list's selection with the local rows.
struct RemoteKageSidebarSections: View {
  @Bindable var store: StoreOf<RemoteKageFeature>
  /// The first worktree shortcut slot left after This Mac's rows.
  var firstSlot = 0
  @Shared(.remoteKageSidebarExpansion) private var expansion: RemoteKageSidebarExpansion
  @Shared(.remoteKageWorkspaceFilter) private var workspaceFilter: RemoteKageWorkspaceFilter
  @Shared(.sidebarActiveProjectsFirst) private var activeProjectsFirst: Bool
  @Shared(.sidebarNestWorktreesByBranch) private var nestWorktreesByBranch: Bool
  @Shared(.settingsFile) private var settingsFile
  @Shared(.sidebarThisMacColor) private var thisMacColor
  @Shared(.sidebarMachineHeadingColor) private var headingColor
  @Shared(.sidebarMachineRowTint) private var rowTint
  @Shared(.sidebarMachineGuideColor) private var guideColor

  var body: some View {
    let model = RemoteKageSidebarModel.make(
      hosts: store.hosts, hostStates: store.hostStates, notificationReads: store.notificationReads)
    let rows = SidebarHotkeyTargets.remoteRows(
      in: model, expansion: expansion, workspaceFilter: workspaceFilter, activeFirst: activeProjectsFirst,
      nestByBranch: nestWorktreesByBranch)
    let hints = SidebarShortcutHints.remote(
      slots: SidebarHotkeyTargets.remoteSlots(rows, firstSlot: firstSlot),
      overrides: settingsFile.global.shortcutOverrides)
    let machineStyles = SidebarMachineColors.styles(
      hosts: store.hosts, thisMac: thisMacColor,
      visuals: SidebarMachineVisuals(headingColor: headingColor, rowTint: rowTint, guideColor: guideColor))
    ForEach(Array(model.hosts.enumerated()), id: \.element.id) { index, host in
      RemoteKageHostSection(
        store: store,
        host: host,
        isFirst: index == 0,
        isHostExpanded: hostBinding(for: host.id),
        workspaceID: workspaceBinding(for: host.id)
      )
      .environment(\.sidebarMachineStyle, machineStyles.hosts[host.id])
    }
    .environment(\.remoteKageShortcutHints, hints)
  }

  private func hostBinding(for hostID: RemoteKageHost.ID) -> Binding<Bool> {
    Binding(
      get: { expansion.isHostExpanded(hostID) },
      set: { isExpanded in $expansion.withLock { $0.setHost(hostID, expanded: isExpanded) } }
    )
  }

  private func workspaceBinding(for hostID: RemoteKageHost.ID) -> Binding<String?> {
    Binding(
      get: { workspaceFilter.workspaceID(for: hostID) },
      set: { workspaceID in $workspaceFilter.withLock { $0.setWorkspace(workspaceID, for: hostID) } }
    )
  }
}

private struct RemoteKageHostSection: View {
  let store: StoreOf<RemoteKageFeature>
  let host: RemoteKageSidebarModel.Host
  let isFirst: Bool
  @Binding var isHostExpanded: Bool
  @Binding var workspaceID: String?
  @Shared(.sidebarActiveProjectsFirst) private var activeProjectsFirst: Bool
  @Environment(\.sidebarMachineStyle) private var machineStyle

  var body: some View {
    let groups = host.groups ?? []
    let repositories = RemoteKageSidebarModel.visibleRepositories(
      in: groups, workspaceID: workspaceID, activeFirst: activeProjectsFirst)
    let workspaces = RemoteKageSidebarModel.workspaces(in: groups)
    SidebarMachineHeading(
      title: host.name,
      systemImage: "desktopcomputer",
      status: host.indicator,
      isExpanded: $isHostExpanded,
      summary: host.groups.map { _ in
        SidebarMachineGroup.headingSummary(count: repositories.count, hasWorkspacePicker: !workspaces.isEmpty)
      },
      isAwaitingInput: host.isAwaitingInput,
      hasUnreadNotifications: host.hasUnreadNotifications,
      showsDivider: true,
      commands: .remoteHost(host.id, store)
    ) {
      if !workspaces.isEmpty {
        RemoteKageWorkspaceMenu(
          hostName: host.name,
          workspaces: workspaces,
          title: RemoteKageSidebarModel.pickerTitle(in: groups, workspaceID: workspaceID),
          workspaceID: $workspaceID
        )
      }
    }
    // Debug sandbox driver for the update row; one install is enough.
    .modifier(RemoteKageUpdateDebugTriggerIfFirst(store: store, isFirst: isFirst))
    RemoteKageUpdateRow(store: store, hostID: host.id)
    RemoteKageRepositoryOperationRows(store: store, hostID: host.id, hostName: host.name)
    if isHostExpanded {
      if host.groups == nil {
        RemoteKageHostStatusRow(indicator: host.indicator)
      } else if repositories.isEmpty {
        Text("No projects on this host")
          .appFont(.footnote)
          .foregroundStyle(.secondary)
          .selectionDisabled()
          .moveDisabled(true)
      }
      ForEach(Array(repositories.enumerated()), id: \.element.id) { band, repository in
        RemoteKageRepositorySection(hostID: host.id, hostName: host.name, repository: repository)
          .environment(\.sidebarProjectBand, band)
      }
    }
  }
}

private struct RemoteKageUpdateDebugTriggerIfFirst: ViewModifier {
  let store: StoreOf<RemoteKageFeature>
  let isFirst: Bool

  func body(content: Content) -> some View {
    if isFirst {
      content.modifier(RemoteKageUpdateDebugTrigger(store: store))
    } else {
      content
    }
  }
}

/// The workspace picker on a host's heading: the host's workspaces, or all of
/// its projects. The same label as This Mac's (`SidebarWorkspaceMenuLabel`).
private struct RemoteKageWorkspaceMenu: View {
  let hostName: String
  let workspaces: [RemoteKageSidebarModel.Workspace]
  let title: String
  @Binding var workspaceID: String?

  var body: some View {
    Menu {
      choice(SidebarWorkspacePicker.allProjectsTitle, id: nil)
      Divider()
      ForEach(workspaces) { workspace in
        choice(workspace.name, id: workspace.id)
      }
    } label: {
      SidebarWorkspaceMenuLabel(title: title)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .accessibilityLabel("Switch workspace on \(hostName)")
    .accessibilityValue(title)
    .help("Show one of \(hostName)'s workspaces, or all of its projects (now \(title))")
  }

  private func choice(_ name: String, id: String?) -> some View {
    Button {
      withAnimation(.easeInOut(duration: 0.15)) { workspaceID = id }
    } label: {
      if workspaceID == id {
        Label(name, systemImage: "checkmark")
      } else {
        Text(name)
      }
    }
  }
}

/// A remote project laid out like a local repository: a git repository is a
/// `Section` under `RepoSectionHeaderView` with a row per worktree; a folder
/// is a single row in a headerless section, like a local folder.
private struct RemoteKageRepositorySection: View {
  let hostID: RemoteKageHost.ID
  let hostName: String
  let repository: RemoteKageSidebarModel.Repository
  /// The local setting: remote worktrees nest by branch exactly when local ones do.
  @Shared(.sidebarNestWorktreesByBranch) private var nestWorktreesByBranch: Bool
  @Shared(.remoteKageSidebarExpansion) private var expansion: RemoteKageSidebarExpansion
  @Environment(\.sidebarProjectBand) private var band
  @Environment(\.sidebarMachineStyle) private var machineStyle

  var body: some View {
    switch repository.layout {
    case .folderRow(let worktree):
      Section {
        RemoteKageWorktreeRowView(
          hostName: hostName,
          repositoryName: repository.name,
          title: repository.name,
          isFolder: true,
          tint: repository.color,
          worktree: worktree
        )
        .tag(SidebarSelection.remoteKage(worktree.selection))
        .listRowBackground(SidebarProjectBackdrop(band: band, machineStyle: machineStyle))
      } header: {
        EmptyView()
      }
    case .section:
      Section {
        let rows = RemoteKageBranchNesting.rows(
          for: repository,
          nestByBranch: nestWorktreesByBranch,
          collapsed: expansion.collapsedBranchGroups(host: hostID, repository: repository.id)
        )
        let guides = SidebarTreeGuides.guides(depths: rows.map(\.depth))
        ForEach(Array(zip(rows, guides)), id: \.0.id) { row, guide in
          switch row {
          case .worktree(let worktree, let depth, let title):
            RemoteKageWorktreeRowView(
              hostName: hostName,
              repositoryName: repository.name,
              title: title,
              isFolder: false,
              tint: nil,
              worktree: worktree
            )
            .listRowInsets(.leading, CGFloat(depth) * SidebarNestLayout.indentStep + SidebarTreeLayout.gutter)
            .tag(SidebarSelection.remoteKage(worktree.selection))
            .listRowBackground(
              SidebarProjectBackdrop(band: band, guide: guide, depth: depth, machineStyle: machineStyle))
          case .group(let group):
            RemoteKageBranchGroupHeader(group: group) {
              $expansion.withLock {
                $0.setBranchGroup(host: hostID, repository: repository.id, group.key, expanded: group.isCollapsed)
              }
            }
            .listRowInsets(.leading, CGFloat(group.depth) * SidebarNestLayout.indentStep + SidebarTreeLayout.gutter)
            .listRowBackground(
              SidebarProjectBackdrop(band: band, guide: guide, depth: group.depth, machineStyle: machineStyle))
          }
        }
      } header: {
        RepoSectionHeaderView(name: repository.name, customTitle: nil, color: repository.color, isRemoving: false)
      }
    }
  }
}

/// A remote worktree row, drawn like a local one (`SidebarItemView`): the
/// branch glyph (a folder's glyph for a folder) in the 16 pt leading slot,
/// the title in body text, the agent badges on the right.
private struct RemoteKageWorktreeRowView: View {
  let hostName: String
  let repositoryName: String
  let title: String
  let isFolder: Bool
  let tint: RepositoryColor?
  let worktree: RemoteKageSidebarModel.Worktree
  @Environment(\.remoteKageShortcutHints) private var shortcutHints

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if isFolder {
          Image(systemName: "folder")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .fontWeight(.semibold)
            .foregroundStyle(tint?.color ?? .secondary)
        } else {
          Image("git-branch")
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .foregroundStyle(.secondary)
        }
      }
      .opacity(0.6)
      .frame(width: SidebarNestLayout.leadingSlotWidth, height: 16)
      .accessibilityHidden(true)
      Text(title)
        .appFont(.body, weight: worktree.isAwaitingInput ? .semibold : nil)
        .lineLimit(1)
      Spacer(minLength: 4)
      if worktree.isAwaitingInput {
        RemoteKageAwaitingInputMark()
      }
      if worktree.unknownAgentCount > 0 {
        Image(systemName: "sparkles")
          .imageScale(.small)
          .foregroundStyle(.secondary)
          .help("\(worktree.unknownAgentCount) agent(s) of a kind this Kage doesn't recognize")
          .accessibilityLabel("\(worktree.unknownAgentCount) other agents")
      }
      AgentAvatarGroupView(instances: worktree.agents)
      if worktree.unreadNotificationCount > 0 {
        SidebarUnreadDot()
      }
      if let hint = shortcutHints[worktree.selection] {
        SidebarShortcutHintText(hint: hint)
      }
    }
    .contentShape(.rect)
    .moveDisabled(true)
    .help(helpText)
  }

  private var helpText: String {
    let tabs = worktree.tabCount == 1 ? "1 tab" : "\(worktree.tabCount) tabs"
    let waiting = worktree.isAwaitingInput ? " · waiting for input" : ""
    let unread = worktree.unreadNotificationCount > 0 ? " · \(worktree.unreadNotificationCount) unread" : ""
    return "\(hostName) · \(repositoryName) · \(worktree.name) (\(tabs)\(waiting)\(unread))"
  }
}

/// A branch path group among a remote repository's worktrees, like the local
/// sidebar's group header: click to collapse or expand; a collapsed group shows
/// what its worktrees are up to.
private struct RemoteKageBranchGroupHeader: View {
  let group: RemoteKageBranchNesting.Group
  let toggle: () -> Void

  var body: some View {
    Button {
      withAnimation(.easeOut(duration: 0.2)) { toggle() }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "chevron.right")
          .appFont(.caption, weight: .semibold)
          .foregroundStyle(.secondary)
          .rotationEffect(.degrees(group.isCollapsed ? 0 : 90))
          .animation(.easeInOut(duration: 0.15), value: group.isCollapsed)
          .frame(width: SidebarNestLayout.groupChevronWidth)
          .padding(.trailing, SidebarNestLayout.leadingSlotWidth - SidebarNestLayout.groupChevronWidth)
          .accessibilityHidden(true)
        Text(group.label)
          .appFont(.body)
          .lineLimit(1)
        Spacer(minLength: 0)
        if group.isCollapsed {
          if group.isAwaitingInput {
            RemoteKageAwaitingInputMark()
          }
          AgentAvatarGroupView(instances: Array(group.worktrees.flatMap(\.agents).prefix(3)))
        }
      }
      .contentShape(.interaction, .rect)
    }
    .buttonStyle(.plain)
    .moveDisabled(true)
    .help(group.isCollapsed ? "Expand \(group.label)" : "Collapse \(group.label)")
    .accessibilityLabel("\(group.label) group, \(group.isCollapsed ? "collapsed" : "expanded")")
  }
}

/// Marks a remote worktree, tab or host with an agent waiting for input.
struct RemoteKageAwaitingInputMark: View {
  var body: some View {
    Image(systemName: "exclamationmark.bubble.fill")
      .imageScale(.small)
      .foregroundStyle(.orange)
      .help("An agent is waiting for your input")
      .accessibilityLabel("Waiting for input")
  }
}

private struct RemoteKageHostStatusRow: View {
  let indicator: RemoteKageHostIndicator

  var body: some View {
    Label {
      Text(indicator.label)
        .appFont(.footnote)
        .foregroundStyle(.secondary)
    } icon: {
      Image(systemName: indicator.systemImage)
        .foregroundStyle(indicator.tint.color)
        .accessibilityHidden(true)
    }
    .help(indicator.help)
    .moveDisabled(true)
  }
}

extension RemoteKageHostIndicator.Tint {
  var color: Color {
    switch self {
    case .green: .green
    case .orange: .orange
    case .red: .red
    case .yellow: .yellow
    case .secondary: .secondary
    }
  }
}
