import Foundation
import Sharing

/// This Mac's machine heading, which the sidebar shows once a remote Kage
/// host is configured. Every machine (this Mac and each host) gets the same
/// heading (`SidebarMachineHeading`) as a peer at the top level; there is no
/// separate "Remote Hosts" group. With no host configured there is no heading
/// and the sidebar renders as it always did.
enum SidebarMachineGroup: String, Equatable, Sendable, CaseIterable {
  case thisMac

  var title: String { "This Mac" }

  var systemImage: String { "laptopcomputer" }

  /// The short count shown on a collapsed machine heading.
  func summary(count: Int) -> String {
    Self.projectSummary(count: count)
  }

  /// The collapsed heading's summary next to the workspace picker: just the
  /// number (the name beside it is the workspace, so "projects" would only
  /// crowd it out).
  func compactSummary(count: Int) -> String {
    "\(count)"
  }

  /// A collapsed machine heading's summary, the same rule for every machine:
  /// the bare count beside a workspace picker, "N projects" without one.
  static func headingSummary(count: Int, hasWorkspacePicker: Bool) -> String {
    hasWorkspacePicker ? "\(count)" : projectSummary(count: count)
  }

  /// "3 projects": what a collapsed machine heading hides.
  static func projectSummary(count: Int) -> String {
    switch count {
    case 0: "No projects"
    case 1: "1 project"
    default: "\(count) projects"
    }
  }

  /// The group a sidebar selection lives in, so a selection made while it is
  /// collapsed (hotkey, notification click, palette) can open it. A remote
  /// selection opens its own host instead (`SidebarMachineGroupsReveal`).
  static func containing(_ selection: SidebarSelection?) -> Self? {
    switch selection {
    case .worktree, .archivedWorktrees, .failedRepository: .thisMac
    case .remoteKage, nil: nil
    }
  }
}

/// Pure decisions behind the machine groups, kept out of the views so they
/// are testable and so `SidebarListView` only carries one-line calls.
enum SidebarMachineGroups {
  static func showsGroupHeaders(hostCount: Int) -> Bool {
    hostCount > 0
  }

  /// The local sections to render. Collapsing "This Mac" feeds an empty
  /// array into the sidebar's `ForEach`; the `onMove` offsets stay correct
  /// because nothing is draggable while the group is closed. Without remote
  /// hosts there is no header to reopen the group, so nothing is ever hidden.
  static func visibleLocalSections<Section>(
    _ sections: [Section],
    hasRemoteHosts: Bool,
    isThisMacExpanded: Bool
  ) -> [Section] {
    guard hasRemoteHosts, !isThisMacExpanded else { return sections }
    return []
  }
}

nonisolated extension SharedReaderKey where Self == AppStorageKey<Bool>.Default {
  /// "This Mac" group open / closed. Open by default.
  static var sidebarThisMacExpanded: Self {
    Self[.appStorage("sidebarThisMacExpanded"), default: true]
  }
}
