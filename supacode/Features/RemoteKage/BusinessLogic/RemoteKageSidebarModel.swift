import Foundation
import SupacodeSettingsShared

/// What the sidebar's remote Kage host sections render, derived purely from
/// `RemoteKageFeature` state. Remote rows never enter `SidebarStructure` or
/// `sidebarItems`: the host sections read only this projection, so a poll
/// tick invalidates the remote sections and nothing local.
struct RemoteKageSidebarModel: Equatable {
  var hosts: [Host]

  /// Some agent on any host waits for input (shown on the "Remote Hosts"
  /// group header while it is collapsed).
  var isAwaitingInput: Bool { hosts.contains(where: \.isAwaitingInput) }

  struct Host: Equatable, Identifiable {
    let id: RemoteKageHost.ID
    var name: String
    var indicator: RemoteKageHostIndicator
    /// nil until the host's first snapshot: the section shows one status row.
    var groups: [Group]?
    /// Some agent on the host waits for input (shown on the header, so a
    /// collapsed section still says so).
    var isAwaitingInput: Bool
    /// Some worktree on the host has an unread notification (shown on the
    /// header, so a collapsed section still says so).
    var hasUnreadNotifications = false
  }

  /// One of the host's workspaces, or its ungrouped repositories (last).
  struct Group: Equatable, Identifiable {
    enum GroupID: Hashable {
      case workspace(String)
      case ungrouped
    }

    let id: GroupID
    /// The workspace name; for ungrouped repositories "Other Projects" when
    /// they follow workspace groups, nil when the host has no workspaces.
    var title: String?
    var repositories: [Repository]

    /// Some worktree in the group waits for input (shown on a collapsed group).
    var isAwaitingInput: Bool {
      repositories.contains { $0.worktrees.contains(where: \.isAwaitingInput) }
    }

    /// Some worktree in the group has an unread notification.
    var hasUnreadNotifications: Bool {
      repositories.contains { $0.worktrees.contains { $0.unreadNotificationCount > 0 } }
    }
  }

  struct Repository: Equatable, Identifiable {
    let id: String
    var name: String
    var color: RepositoryColor?
    var isGitRepository: Bool
    var worktrees: [Worktree]

    /// How the sidebar lays the repository out, the same way as a local one: a
    /// git repository is a project heading over one row per worktree (even
    /// when it has just one), a folder is a single row with no heading.
    var layout: Layout {
      if !isGitRepository, worktrees.count == 1, let worktree = worktrees.first {
        return .folderRow(worktree)
      }
      return .section
    }

    enum Layout: Equatable {
      case section
      case folderRow(Worktree)
    }
  }

  /// A workspace the host's picker offers.
  struct Workspace: Equatable, Identifiable {
    let id: String
    var name: String
  }

  struct Worktree: Equatable, Identifiable {
    let selection: RemoteKageSelection
    var name: String
    var isMain: Bool
    var isPinned: Bool
    var tabCount: Int
    /// Agents across the worktree's tabs that map to a known `SkillAgent`,
    /// error first, then awaiting input (like the local sidebar's badges).
    var agents: [AgentPresenceFeature.AgentInstance]
    /// Agents of a kind this Mac's Kage doesn't know (a newer host).
    var unknownAgentCount: Int
    var isAwaitingInput: Bool
    var isBusy: Bool
    /// The branch to nest by (`HostSnapshot.Worktree.branch`); nil from an older host.
    var branch: String?
    /// The host's unread notifications for the worktree, minus the reads and
    /// dismissals still pending here. 0 when unknown (an older host).
    var unreadNotificationCount = 0

    var id: RemoteKageSelection { selection }
  }

  static let ungroupedTitle = "Other Projects"

  /// The workspaces the host's picker offers: those holding a project, in the
  /// host's switcher order.
  static func workspaces(in groups: [Group]) -> [Workspace] {
    groups.compactMap { group in
      guard case .workspace(let id) = group.id else { return nil }
      return Workspace(id: id, name: group.title ?? id)
    }
  }

  /// The repositories the host's section lists: every group's for all projects
  /// (or a workspace the host no longer has), else the chosen workspace's.
  static func visibleRepositories(in groups: [Group], workspaceID: String?, activeFirst: Bool = false) -> [Repository] {
    let repositories =
      if let workspaceID, let group = groups.first(where: { $0.id == .workspace(workspaceID) }) {
        group.repositories
      } else {
        groups.flatMap(\.repositories)
      }
    guard activeFirst else { return repositories }
    let activeIDs = Set(repositories.filter(\.isActive).map(\.id))
    return SidebarActiveProjects.lifted(repositories) { activeIDs.contains($0.id) }
  }

  /// The picker's label: the chosen workspace's name, or "All Projects".
  static func pickerTitle(in groups: [Group], workspaceID: String?) -> String {
    let name = workspaceID.flatMap { id in workspaces(in: groups).first(where: { $0.id == id })?.name }
    return SidebarWorkspacePicker.title(activeWorkspaceName: name)
  }

  static func make(
    hosts: [RemoteKageHost],
    hostStates: [RemoteKageHost.ID: RemoteKageFeature.HostState],
    notificationReads: [RemoteKageHost.ID: RemoteKageNotificationReads] = [:]
  ) -> Self {
    Self(
      hosts: hosts.map { host in
        let hostState = hostStates[host.id] ?? RemoteKageFeature.HostState()
        let snapshot = hostState.lastSnapshot
        let groups = snapshot.map {
          groups(for: $0, hostID: host.id, reads: notificationReads[host.id])
        }
        let isAwaitingInput = groups?.contains(where: \.isAwaitingInput) ?? false
        return Host(
          id: host.id,
          name: host.name,
          indicator: RemoteKageHostIndicator.make(status: hostState.status, snapshot: snapshot),
          groups: groups,
          isAwaitingInput: isAwaitingInput,
          hasUnreadNotifications: groups?.contains(where: \.hasUnreadNotifications) ?? false
        )
      }
    )
  }

  /// What must be open for a selected remote worktree to be visible: its
  /// host and, once the snapshot is known, the workspace holding it.
  struct RevealTarget: Equatable {
    var hostID: RemoteKageHost.ID
    var groupID: Group.GroupID?
    /// The repository and branch holding the worktree, so the branch groups
    /// above it open too (`RemoteKageBranchNesting`).
    var repositoryID: String?
    var branch: String?
  }

  func revealTarget(for selection: RemoteKageSelection?) -> RevealTarget? {
    guard let selection, let host = hosts.first(where: { $0.id == selection.hostID }) else { return nil }
    for group in host.groups ?? [] {
      for repository in group.repositories {
        guard let worktree = repository.worktrees.first(where: { $0.selection == selection }) else { continue }
        return RevealTarget(
          hostID: host.id,
          groupID: group.id,
          repositoryID: repository.id,
          branch: worktree.branch ?? worktree.name
        )
      }
    }
    return RevealTarget(hostID: host.id, groupID: nil)
  }

  /// The host's own grouping: its workspaces in switcher order (empty ones
  /// omitted), each with its repositories in sidebar order, then the
  /// repositories in no (or an unknown) workspace.
  static func groups(
    for snapshot: HostSnapshot,
    hostID: RemoteKageHost.ID,
    reads: RemoteKageNotificationReads? = nil
  ) -> [Group] {
    let workspaceIDs = Set(snapshot.workspaces.map(\.id))
    var groups: [Group] = snapshot.workspaces.compactMap { workspace in
      let repositories = snapshot.repositories
        .filter { $0.workspaceID == workspace.id }
        .map { repository(from: $0, hostID: hostID, reads: reads) }
      guard !repositories.isEmpty else { return nil }
      return Group(id: .workspace(workspace.id), title: workspace.name, repositories: repositories)
    }
    let ungrouped = snapshot.repositories
      .filter { repository in repository.workspaceID.map { !workspaceIDs.contains($0) } ?? true }
      .map { repository(from: $0, hostID: hostID, reads: reads) }
    if !ungrouped.isEmpty {
      groups.append(
        Group(id: .ungrouped, title: groups.isEmpty ? nil : ungroupedTitle, repositories: ungrouped)
      )
    }
    return groups
  }

  /// The worktree's unread count with the pending reads applied; 0 for a host
  /// that does not report notifications (never read as "unread").
  static func unreadNotificationCount(
    of worktree: HostSnapshot.Worktree,
    reads: RemoteKageNotificationReads?
  ) -> Int {
    guard let count = worktree.unreadNotificationCount ?? worktree.notifications?.count else { return 0 }
    guard let reads else { return count }
    return reads.unreadCount(count, among: worktree.notifications ?? [], worktreeID: worktree.id)
  }

  /// Every agent across `tabs`, duplicates kept, as badge instances.
  static func agentInstances(
    for tabs: [HostSnapshot.Tab]
  ) -> (known: [AgentPresenceFeature.AgentInstance], unknownCount: Int) {
    var known: [AgentPresenceFeature.AgentInstance] = []
    var unknownCount = 0
    for agent in tabs.flatMap(\.agents) {
      guard let kind = SkillAgent(rawValue: agent.kind) else {
        unknownCount += 1
        continue
      }
      let activity = AgentPresenceFeature.Activity(rawValue: agent.activity) ?? .idle
      known.append(AgentPresenceFeature.AgentInstance(agent: kind, activity: activity))
    }
    known.sort { lhs, rhs in
      let lhsError = lhs.activity == .error
      let rhsError = rhs.activity == .error
      if lhsError != rhsError { return lhsError }
      if lhs.awaitingInput != rhs.awaitingInput { return lhs.awaitingInput }
      return lhs.agent.rawValue < rhs.agent.rawValue
    }
    return (known, unknownCount)
  }

  private static func repository(
    from repository: HostSnapshot.Repository,
    hostID: RemoteKageHost.ID,
    reads: RemoteKageNotificationReads?
  ) -> Repository {
    Repository(
      id: repository.id,
      name: repository.name,
      color: repository.color.flatMap { RepositoryColor.parse($0.rawValue) },
      isGitRepository: repository.isGitRepository,
      worktrees: repository.worktrees.map { worktree in
        let agents = agentInstances(for: worktree.tabs)
        return Worktree(
          selection: RemoteKageSelection(hostID: hostID, worktreeID: worktree.id),
          name: worktree.name,
          isMain: worktree.isMain,
          isPinned: worktree.isPinned,
          tabCount: worktree.tabs.count,
          agents: agents.known,
          unknownAgentCount: agents.unknownCount,
          isAwaitingInput: worktree.tabs.contains(where: \.isAwaitingInput),
          isBusy: worktree.tabs.contains(where: \.isBusy),
          branch: worktree.branch,
          unreadNotificationCount: unreadNotificationCount(of: worktree, reads: reads)
        )
      }
    )
  }
}

/// The small status mark on a host's sidebar header, with its tooltip.
struct RemoteKageHostIndicator: Equatable {
  /// Mapped to system colors by the view.
  enum Tint: Equatable {
    case green
    case orange
    case red
    case yellow
    case secondary
  }

  var systemImage: String
  var tint: Tint
  var label: String
  var help: String

  static func make(status: RemoteKageFeature.HostStatus, snapshot: HostSnapshot?) -> Self {
    var indicator: Self =
      switch status {
      case .connecting:
        Self(systemImage: "circle.dotted", tint: .secondary, label: "Connecting…", help: "Connecting…")
      case .online:
        Self(systemImage: "circle.fill", tint: .green, label: "Online", help: "Online")
      case .offline(let message):
        Self(systemImage: "bolt.horizontal.circle", tint: .red, label: "Offline", help: "Offline: \(message)")
      case .kageNotRunning:
        Self(
          systemImage: "pause.circle.fill",
          tint: .orange,
          label: "Kage isn't running",
          help: "Kage isn't running: open Kage on that Mac."
        )
      case .needsUpdate:
        Self(
          systemImage: "arrow.down.circle.fill",
          tint: .yellow,
          label: "Needs update",
          help: "Needs update: update Kage on that Mac."
        )
      }
    if let snapshot {
      indicator.help += "\n\(snapshot.machineName) · Kage \(snapshot.kageVersion)"
    }
    return indicator
  }
}
