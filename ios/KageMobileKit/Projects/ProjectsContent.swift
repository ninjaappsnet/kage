import Foundation

struct ProjectsContent: Equatable {
  var title = "Projects"
  var macs: [MacContent]

  init(_ macs: [MacConnectionFeature.State], forgetting: Set<PairedMac.ID> = []) {
    self.macs = macs.map { MacContent($0, isForgetting: forgetting.contains($0.id)) }
  }
}

struct MacContent: Equatable, Identifiable {
  enum List: Equatable {
    case none
    case empty(String)
    case projects([ProjectContent])
  }

  var id: PairedMac.ID
  var name: String
  var isForgetting: Bool
  var status: ConnectionStatus?
  var list: List
  /// False when the Mac's Kage is too old to report unread notifications and pull requests.
  var reportsNews: Bool

  init(_ mac: MacConnectionFeature.State, isForgetting: Bool = false) {
    id = mac.id
    name = mac.snapshot?.machineName ?? mac.mac.macName
    self.isForgetting = isForgetting
    status = isForgetting ? ConnectionStatus(text: "Forgetting \(name)…", isWorking: true) : ConnectionStatus(mac)
    reportsNews = mac.snapshot?.reportsNews ?? true
    list =
      switch mac.snapshot?.repositories {
      case nil: .none
      case .some(let projects) where projects.isEmpty: .empty("No projects on this Mac yet.")
      case .some(let projects): .projects(projects.map { ProjectContent($0, mac: mac.id) })
      }
  }
}

struct ConnectionStatus: Equatable {
  var text: String
  var isWorking = false
  var isStopped = false

  init?(_ mac: MacConnectionFeature.State) {
    switch mac.phase {
    case .idle where mac.isHeldBack: self.init(text: "Connecting…", isWorking: true)
    case .idle: self.init(text: "Not connected.")
    case .connecting: self.init(text: "Connecting…", isWorking: true)
    case .connected:
      if let problem = mac.snapshotProblem {
        self.init(text: problem)
      } else if mac.snapshot == nil {
        self.init(text: "Loading projects…", isWorking: true)
      } else {
        return nil
      }
    case .waiting: self.init(text: [mac.problem, "Trying again…"].compactMap(\.self).joined(separator: " "))
    case .stopped(let reason): self.init(text: reason.message, isStopped: true)
    }
  }

  init(text: String, isWorking: Bool = false, isStopped: Bool = false) {
    self.text = text
    self.isWorking = isWorking
    self.isStopped = isStopped
  }
}

extension MacConnectionFeature.StopReason {
  var message: String {
    switch self {
    case .hostIdentityChanged:
      "This Mac's identity changed, so Kage stopped connecting. If you replaced or reset it, forget it and pair again."
    case .notAccepted:
      "This Mac no longer accepts this device. If it was removed there, forget this Mac and pair again."
    case .keyUnusable: KageSSHError.keyUnusable.localizedDescription
    }
  }
}

struct ProjectContent: Equatable, Identifiable {
  var id: String
  var name: String
  var worktrees: [WorktreeContent]

  init(_ project: MacSnapshot.Project, mac: PairedMac.ID) {
    id = project.id
    name = project.name
    worktrees = project.worktrees.map { WorktreeContent($0, mac: mac) }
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

  init(_ worktree: MacSnapshot.Worktree, mac: PairedMac.ID) {
    id = worktree.id
    self.mac = mac
    name = worktree.name
    branch = worktree.branch == worktree.name ? nil : worktree.branch
    tabs = worktree.tabs.map { TabContent($0, mac: mac) }
    files = worktree.path.map { FilesFeature.Worktree(mac: mac, name: worktree.name, path: $0) }
    pullRequest = worktree.news.pullRequest.map(PullRequestMark.init)
  }
}

struct TabContent: Equatable, Identifiable {
  var id: ProjectsFeature.OpenTab
  var title: String
  var agents: String?
  var isAwaitingInput: Bool

  init(_ tab: MacSnapshot.Tab, mac: PairedMac.ID) {
    id = ProjectsFeature.OpenTab(mac: mac, tab: tab.id)
    title = tab.title
    agents = tab.agents.isEmpty ? nil : tab.agents.map(\.summary).joined(separator: ", ")
    isAwaitingInput = tab.isAwaitingInput
  }
}

extension MacSnapshot.Agent {
  var summary: String { [name, activity.label].compactMap(\.self).joined(separator: ": ") }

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

extension MacSnapshot.Activity {
  fileprivate var label: String? {
    switch self {
    case .awaitingInput: "waiting for you"
    case .busy: "working"
    case .idle: "idle"
    case .error: "stopped with an error"
    case .compacting: "compacting"
    case .unknown: nil
    }
  }
}
