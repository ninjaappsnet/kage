import ComposableArchitecture

/// What was chosen on the first screen, and the pages open there. Only in memory, and it outlasts the app's lock.
@ObservableState
struct SessionListState: Equatable {
  var pages: [SessionListPage] = []
  var folded: Set<PairedMac.ID> = []
  /// Nil for all workspaces.
  var workspace: String?
  /// The rows that show the names of their subagents.
  var openSubagents: Set<SubagentsRow> = []
}

@CasePathable
public enum SessionListAction: Equatable, Sendable {
  case pagesChanged([SessionListPage])
  case foldChanged(PairedMac.ID, isFolded: Bool)
  case workspaceChosen(String?)
  case subagentsTapped(SubagentsRow)
}

public enum SessionListPage: Hashable, Sendable {
  case allProjects
  case project(ProjectPlace)
}

/// A project of one paired Mac.
public struct ProjectPlace: Hashable, Sendable {
  var mac: PairedMac.ID
  var project: MacSnapshot.Project.ID
}

struct SessionListPresenter: Reducer {
  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    Reduce { state, action in
      switch action {
      case .sessionList(.pagesChanged(let pages)):
        state.sessionList.pages = pages
      case .sessionList(.foldChanged(let mac, isFolded: true)):
        state.sessionList.folded.insert(mac)
      case .sessionList(.foldChanged(let mac, isFolded: false)):
        state.sessionList.folded.remove(mac)
      case .sessionList(.workspaceChosen(let name)):
        state.sessionList.workspace = name
      case .sessionList(.subagentsTapped(let row)):
        state.toggleSubagents(in: row)
      case .onScreenChanged(false):
        state.sessionList.openSubagents = []
      case .unread(.opened(let worktree, _)) where state.unread.worktree == worktree:
        if let project = state.project(of: worktree) { state.sessionList.pages = [.project(project)] }
      default:
        break
      }
      state.dropWhatIsGone()
      return .none
    }
  }
}

extension ProjectsFeature.State {
  /// The names of the workspaces the paired Macs report, in the order of the Macs.
  var reportedWorkspaces: [String] {
    var names: [String] = []
    for name in shownMacs.flatMap({ $0.snapshot?.workspaces ?? [] }).map(\.name) where !names.contains(name) {
      names.append(name)
    }
    return names
  }

  func project(at place: ProjectPlace) -> MacSnapshot.Project? {
    guard let mac = macs[id: place.mac], !mac.isForgotten else { return nil }
    return mac.snapshot?.repositories.first { $0.id == place.project }
  }

  fileprivate func project(of place: MacWorktree) -> ProjectPlace? {
    macs[id: place.mac]?.snapshot?.repositories
      .first { $0.worktrees.contains { $0.id == place.worktree } }
      .map { ProjectPlace(mac: place.mac, project: $0.id) }
  }

  fileprivate mutating func dropWhatIsGone() {
    if let workspace = sessionList.workspace, !reportedWorkspaces.contains(workspace) { sessionList.workspace = nil }
    let gone = sessionList.pages.firstIndex { page in
      guard case .project(let place) = page else { return false }
      return project(at: place) == nil
    }
    if let gone { sessionList.pages.removeSubrange(gone...) }
    closeSubagentsThatAreGone()
  }
}
