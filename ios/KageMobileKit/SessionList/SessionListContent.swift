import Foundation

/// The first screen: the sessions that need somebody over all Macs, then each Mac with its other sessions by project.
struct SessionListContent: Equatable {
  var workspaces: [String]
  /// Nil for all workspaces.
  var workspace: String?
  var needsYou: [ListedSession] = []
  /// How many more need somebody in other workspaces.
  var needsYouElsewhere = 0
  var macs: [MacSessions] = []
  /// Nil while nobody searches for anything.
  var found: [SearchHit]?
  /// Says that no agent runs anywhere.
  var quiet: String?

  var projectCount: Int { macs.reduce(0) { $0 + $1.projects.count } }

  /// Some project here can hold a new conversation, now or once its Mac is back.
  var offersNewConversation: Bool { macs.contains { !$0.startable.isEmpty } }

  init(_ state: ProjectsFeature.State) {
    let shown = state.shownMacs
    workspaces = state.reportedWorkspaces
    workspace = state.sessionList.workspace
    let unread = state.unreadTabs
    for mac in shown {
      var sessions = MacSessions(mac, among: shown.count, state)
      for project in mac.snapshot?.repositories ?? [] {
        let listed = ProjectSessions(project, on: mac, among: shown.count, unread: unread)
        let needing = listed.sessions.filter(\.mark.needsSomebody)
        guard workspace == nil || workspace == mac.snapshot?.workspace(of: project) else {
          needsYouElsewhere += needing.count
          continue
        }
        needsYou += needing
        sessions.needsYou += needing.count
        sessions.projects.append(listed)
      }
      macs.append(sessions)
    }
    quiet = quietWords
    found = state.searchHits
  }

  private var quietWords: String? {
    let current = macs.filter(\.showsSessions)
    guard needsYou.isEmpty, needsYouElsewhere == 0, current.contains(where: { !$0.projects.isEmpty }),
      macs.allSatisfy(\.active.isEmpty)
    else { return nil }
    let place =
      if let workspace { "in \(workspace)" } else if macs.count == 1 {
        "on this Mac"
      } else if current.count == macs.count {
        "on your Macs"
      } else { "on the Macs that are connected" }
    return "No agent is running \(place)."
  }

  /// The Macs with their projects as All Projects lists them.
  var macsWithProjects: [MacSessions] {
    macs.filter { workspace == nil || !$0.projects.isEmpty || $0.status != nil }
  }
}

/// One Mac's heading and what stands under it.
struct MacSessions: Equatable, Identifiable {
  static let noProjects = "No projects on this Mac yet."

  var id: PairedMac.ID
  var name: String
  var isForgetting: Bool
  var status: ConnectionStatus?
  /// False when the Mac's Kage is too old to report unread notifications and pull requests.
  var reportsNews: Bool
  var showsSessions: Bool
  var hasNoProjects: Bool
  var canFold: Bool
  var isFolded: Bool
  /// Why no conversation can start there now.
  var obstacle: ConnectionStatus?
  /// How many of its sessions stand under "Needs You".
  var needsYou = 0
  /// All of them, or those of the chosen workspace.
  var projects: [ProjectSessions] = []

  /// The projects with a worktree to start Claude in.
  var startable: [ProjectSessions] { projects.filter { $0.worktreeCount > 0 } }

  /// The projects with a session that doesn't stand under "Needs You".
  var active: [ProjectSessions] { projects.filter { !$0.others.isEmpty } }

  var shownProjects: [ProjectSessions] { isFolded ? [] : active }

  /// What a folded Mac says of its sessions.
  var hidden: String? {
    guard isFolded, showsSessions else { return nil }
    let count = active.reduce(0) { $0 + $1.others.count }
    return count == 0 ? noSessions : SessionListWords.sessions(count)
  }

  /// Stands in the place of an open Mac's sessions when it has none.
  var notice: String? {
    guard !isFolded else { return nil }
    if hasNoProjects { return Self.noProjects }
    return showsSessions && active.isEmpty ? noSessions : nil
  }

  private var noSessions: String { needsYou > 0 ? "No other sessions" : "No sessions" }

  init(_ mac: MacConnectionFeature.State, among count: Int, _ state: ProjectsFeature.State) {
    id = mac.id
    name = mac.shownName
    isForgetting = state.push.forgetting.contains(mac.id)
    status = isForgetting ? ConnectionStatus(text: "Forgetting \(name)…", isWorking: true) : ConnectionStatus(mac)
    if isForgetting || !mac.showsSessions {
      obstacle = status
    } else if mac.snapshot?.isTooOldToStartClaude == true {
      obstacle = ConnectionStatus(text: "Update Kage on \(name) to start a conversation from this device.")
    }
    reportsNews = mac.snapshot?.reportsNews ?? true
    showsSessions = mac.showsSessions
    hasNoProjects = mac.snapshot?.repositories.isEmpty == true
    canFold = count > 1
    isFolded = canFold && state.sessionList.folded.contains(mac.id)
  }
}

struct ProjectSessions: Equatable, Identifiable {
  var place: ProjectPlace
  var name: String
  var worktreeCount: Int
  var sessions: [ListedSession]

  var id: ProjectPlace { place }

  /// The sessions under the project's own heading.
  var others: [ListedSession] { sessions.filter { !$0.mark.needsSomebody } }

  var worktrees: String? { worktreeCount > 1 ? "\(worktreeCount) worktrees" : nil }

  var spoken: String {
    worktrees.map { "\(name), show all \($0)" } ?? "\(name), show project"
  }

  var sessionCount: String? { sessions.isEmpty ? nil : SessionListWords.sessions(sessions.count) }

  init(
    _ project: MacSnapshot.Project, on mac: MacConnectionFeature.State, among macs: Int,
    unread: Set<ProjectsFeature.OpenTab>
  ) {
    let place = ProjectPlace(mac: mac.id, project: project.id)
    (self.place, name, worktreeCount) = (place, project.name, project.worktrees.count)
    guard mac.showsSessions else {
      sessions = []
      return
    }
    sessions = project.worktrees.flatMap { worktree in
      worktree.tabs.filter { !$0.agents.isEmpty }.compactMap { tab in
        let content = TabContent(tab, mac: mac.id, unread: unread)
        guard let mark = content.mark else { return nil }
        let namesWorktree = mark.needsSomebody ? worktree.name != project.name : project.worktrees.count > 1
        return ListedSession(
          tab: content, mark: mark, place: place, project: project.name,
          worktree: namesWorktree ? worktree.name : nil, mac: macs > 1 ? mac.shownName : nil)
      }
    }
  }
}

/// A tab with an agent in it.
struct ListedSession: Equatable, Identifiable {
  var tab: TabContent
  var mark: SessionMark
  var place: ProjectPlace
  var project: String
  /// Nil when the project's name says it already.
  var worktree: String?
  /// Nil with only one Mac.
  var mac: String?

  var id: ProjectsFeature.OpenTab { tab.id }
}

enum SessionListWords {
  static func sessions(_ count: Int) -> String { count == 1 ? "1 session" : "\(count) sessions" }
}

extension MacConnectionFeature.State {
  /// The last snapshot is one to act on: the Mac is connected and the app could read it, or the app makes its first
  /// attempt to reconnect.
  var showsSessions: Bool {
    guard snapshot != nil, snapshotProblem == nil else { return false }
    switch phase {
    case .connected: return true
    case .idle, .connecting, .waiting: return !schedule.hasFailedAgain
    case .stopped: return false
    }
  }
}

extension MacSnapshot {
  fileprivate var isTooOldToStartClaude: Bool {
    let worktrees = repositories.flatMap(\.worktrees)
    return !worktrees.isEmpty && worktrees.allSatisfy { $0.newTabClaudeAccountID == nil }
  }

  func workspace(of project: Project) -> String? {
    workspaces?.first { $0.id == project.workspaceID }?.name
  }
}

extension ProjectsFeature.State {
  var unreadTabs: Set<ProjectsFeature.OpenTab> {
    let items = UnreadContent(self).macs.flatMap(\.items)
    return Set(items.compactMap { item in item.tab.map { ProjectsFeature.OpenTab(mac: item.place.mac, tab: $0) } })
  }
}
