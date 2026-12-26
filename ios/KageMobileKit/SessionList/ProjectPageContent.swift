/// A project's page: all its worktrees with all their tabs.
struct ProjectPageContent: Equatable {
  var name: String
  var mac: String
  var status: ConnectionStatus?
  var worktrees: [WorktreeContent]

  /// Nil once the project or its Mac is gone.
  init?(_ state: ProjectsFeature.State, _ place: ProjectPlace) {
    guard let mac = state.macs[id: place.mac], let project = state.project(at: place) else { return nil }
    name = project.name
    self.mac = mac.shownName
    status = ConnectionStatus(mac)
    let unread = mac.showsSessions ? state.unreadTabs : nil
    worktrees = project.worktrees.map { WorktreeContent($0, mac: mac.id, unread: unread) }
  }
}

struct WorktreeContent: Equatable, Identifiable {
  var id: String
  var mac: PairedMac.ID
  var name: String
  var branch: String?
  var tabs: [TabContent]
  var files: FilesFeature.Worktree?
  var pullRequest: PullRequestMark?
  var place: MacWorktree { MacWorktree(mac: mac, worktree: id) }

  /// Without the unread tabs no tab gets a mark.
  init(_ worktree: MacSnapshot.Worktree, mac: PairedMac.ID, unread: Set<ProjectsFeature.OpenTab>? = nil) {
    id = worktree.id
    self.mac = mac
    name = worktree.name
    branch = worktree.branch == worktree.name ? nil : worktree.branch
    tabs = worktree.tabs.map { TabContent($0, mac: mac, unread: unread) }
    files = worktree.path.map { FilesFeature.Worktree(mac: mac, name: worktree.name, path: $0) }
    pullRequest = worktree.news.pullRequest.map(PullRequestMark.init)
  }
}

struct TabContent: Equatable, Identifiable {
  var id: ProjectsFeature.OpenTab
  var title: String
  /// Nil when no agent but Claude Code is in the tab.
  var agents: String?
  var mark: SessionMark?
  /// Nil without an agent, and on a Mac that is away.
  var subagents: SubagentLine?

  init(_ tab: MacSnapshot.Tab, mac: PairedMac.ID, unread: Set<ProjectsFeature.OpenTab>?) {
    id = ProjectsFeature.OpenTab(mac: mac, tab: tab.id)
    title = tab.title
    agents = tab.agents.contains { $0.kind != "claude" } ? Self.names(of: tab.agents) : nil
    mark = unread.flatMap { SessionMark(tab, isUnread: $0.contains(id)) }
    subagents = unread == nil || tab.agents.isEmpty ? nil : SubagentLine(tab.subagents)
  }

  private static func names(of agents: [MacSnapshot.Agent]) -> String {
    var names: [String] = []
    for name in agents.map(\.name) where !names.contains(name) { names.append(name) }
    return names.joined(separator: ", ")
  }
}

extension MacSnapshot.Agent {
  var name: String {
    switch kind {
    case "antigravity": "Google Antigravity"
    case "claude": "Claude Code"
    case "codex": "Codex"
    case "copilot": "Copilot CLI"
    case "grok": "Grok Code"
    case "hermes": "Hermes"
    case "kimi": "Kimi Code"
    case "kiro": "Kiro CLI"
    case "omp": "Oh My Pi"
    case "opencode": "OpenCode"
    case "pi": "Pi"
    default: kind
    }
  }
}
