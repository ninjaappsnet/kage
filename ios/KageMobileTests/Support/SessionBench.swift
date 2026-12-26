import Foundation

@testable import KageMobileKit

/// The first screen's content over made-up snapshots, without an app or a connection.
@MainActor
struct SessionBench {
  var state = ProjectsFeature.State()

  init(_ snapshots: MacSnapshot...) {
    for snapshot in snapshots {
      var mac = MacConnectionFeature.State(mac: .studio(snapshot.machineName), snapshot: snapshot)
      mac.phase = .connected
      state.macs.append(mac)
    }
  }

  var list: SessionListContent { SessionListContent(state) }

  func mac(_ name: String) -> PairedMac.ID { state.macs.first { $0.mac.macName == name }?.id ?? UUID() }

  func place(_ project: String, on mac: String = "Studio") -> ProjectPlace {
    ProjectPlace(mac: self.mac(mac), project: project)
  }

  func page(_ project: String, on mac: String = "Studio") -> ProjectPageContent? {
    ProjectPageContent(state, place(project, on: mac))
  }

  mutating func reports(_ snapshot: MacSnapshot) { state.macs[id: mac(snapshot.machineName)]?.snapshot = snapshot }
}

extension SessionListContent {
  /// What stands under "Needs You".
  var needing: [String] { needsYou.map(\.tab.title) }

  /// The headings and rows below, as "Studio/app: build, done".
  var listed: [String] {
    macs.flatMap { mac in
      mac.shownProjects.map { "\(mac.name)/\($0.name): " + $0.others.map(\.tab.title).joined(separator: ", ") }
    }
  }

  var marks: [String: SessionMark] {
    let rows = needsYou + macs.flatMap(\.shownProjects).flatMap(\.others)
    return Dictionary(rows.map { ($0.tab.title, $0.mark) }) { first, _ in first }
  }
}

extension MacSnapshot {
  static func made(_ projects: [Project]) -> MacSnapshot { made("Studio", projects) }

  static func made(_ name: String, _ projects: [Project]) -> MacSnapshot {
    MacSnapshot(machineName: name, repositories: projects)
  }
}

extension MacSnapshot.Project {
  static func made(_ name: String, _ worktrees: [MacSnapshot.Worktree], in workspace: String? = nil) -> Self {
    var project = Self(id: "/\(name)", name: name, worktrees: worktrees)
    project.workspaceID = workspace
    return project
  }
}

extension MacSnapshot.Worktree {
  /// The names of the tabs in `unread` have an unread notification.
  static func made(
    _ name: String, _ tabs: [MacSnapshot.Tab], branch: String? = nil, unread: [String] = []
  ) -> Self {
    var worktree = Self(id: "/tree/\(name)", name: name, branch: branch, tabs: tabs, path: "/tree/\(name)")
    worktree.newTabClaudeAccountID = "main"
    worktree.news = MacSnapshot.News(
      unreadCount: unread.count,
      notifications: unread.map {
        MacSnapshot.Notification(id: UUID(), tab: $0, title: "claude", body: "Done", createdAt: TypingPhone.start)
      })
    return worktree
  }
}

extension MacSnapshot.Tab {
  /// A tab whose id is its title, with a Claude in it for each state.
  static func made(_ title: String, _ states: MacSnapshot.Activity...) -> Self {
    Self(id: title, title: title, agents: states.map { MacSnapshot.Agent(kind: "claude", activity: $0) })
  }
}
