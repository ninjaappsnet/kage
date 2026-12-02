import Sharing
import SupacodeSettingsShared

/// "Active Projects First": every machine's sidebar lists projects with an
/// active row ahead of the rest, keeping the usual order inside each block.
enum SidebarActiveProjects {
  /// Whether the projects shown appear in their saved order, ignoring saved
  /// ids that show no section (a hoisted folder, a root still loading).
  static func keepsShownOrder(_ sections: [SidebarStructure.Section], persisted: [Repository.ID]) -> Bool {
    let shown = sections.compactMap(\.projectRepositoryID)
    let shownSet = Set(shown)
    return shown == persisted.filter(shownSet.contains)
  }

  static func lifted<Element>(_ ids: [Element], isActive: (Element) -> Bool) -> [Element] {
    var active: [Element] = []
    var quiet: [Element] = []
    for id in ids {
      if isActive(id) { active.append(id) } else { quiet.append(id) }
    }
    return active + quiet
  }
}

extension SidebarStructure.Section {
  var projectRepositoryID: Repository.ID? {
    switch self {
    case .repository(let id, _), .folder(let id, _),
      .failedRepository(let id, _, _, _, _),
      .environmentBlockedRepository(let id, _, _, _):
      id
    case .highlight, .placeholder:
      nil
    }
  }
}

extension SidebarItemFeature.State {
  /// An agent of any kind (idle included), one waiting or errored, an unread
  /// notification or a running script.
  var makesProjectActive: Bool {
    hasUnseenNotifications || SidebarActiveClassification.classify(self) != nil
  }
}

extension RepositoriesFeature.State {
  /// Projects holding an active row, with the filter the Active list uses:
  /// archived, terminating and missing rows never count.
  func activeProjectRepositoryIDs() -> Set<Repository.ID> {
    Set(activeItems().map(\.repositoryID))
  }

  func activeRowIDs() -> Set<Worktree.ID> {
    Set(activeItems().map(\.id))
  }

  private func activeItems() -> [SidebarItemFeature.State] {
    let archived = archivedWorktreeIDSet
    return sidebarItems.filter { item in
      !archived.contains(item.id) && !item.lifecycle.isTerminating && !item.isMissing && item.makesProjectActive
    }
  }

  func liftingActiveProjects(_ ids: [Repository.ID], when enabled: Bool) -> [Repository.ID] {
    guard enabled else { return ids }
    let active = activeProjectRepositoryIDs()
    return SidebarActiveProjects.lifted(ids, isActive: active.contains)
  }
}

extension RemoteKageSidebarModel.Repository {
  /// A worktree with an agent of any kind (including kinds this Mac doesn't
  /// know), one waiting for input, or an unread notification.
  var isActive: Bool {
    worktrees.contains(where: \.isActive)
  }
}

extension RemoteKageSidebarModel.Worktree {
  var isActive: Bool {
    !agents.isEmpty || unknownAgentCount > 0 || isAwaitingInput || unreadNotificationCount > 0
  }
}

nonisolated extension SharedReaderKey where Self == AppStorageKey<Bool>.Default {
  /// "Active Projects First" View-menu toggle. Replaces the Active section
  /// while on.
  static var sidebarActiveProjectsFirst: Self {
    Self[.appStorage("sidebarActiveProjectsFirst"), default: true]
  }
}
