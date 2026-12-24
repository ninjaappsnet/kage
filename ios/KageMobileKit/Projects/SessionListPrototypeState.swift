import ComposableArchitecture

@ObservableState
struct SessionListState: Equatable {
  var path: [ListPage] = []
  var folded: Set<PairedMac.ID> = []
  var workspace = ""
}

@CasePathable
public enum SessionListAction: Equatable, Sendable {
  case pathChanged([ListPage])
  case foldChanged(PairedMac.ID, Bool)
  case workspaceChosen(String)
}

public enum ListPage: Hashable, Sendable {
  case projects
  case project(ListPlace)
}

public struct ListPlace: Hashable, Sendable {
  var mac: PairedMac.ID
  var project: String
}

struct SessionListPresenter: Reducer {
  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    Reduce { state, action in
      switch action {
      case .sessionList(.pathChanged(let path)): state.sessionList.path = path
      case .sessionList(.foldChanged(let mac, true)): state.sessionList.folded.insert(mac)
      case .sessionList(.foldChanged(let mac, false)): state.sessionList.folded.remove(mac)
      case .sessionList(.workspaceChosen(let name)): state.sessionList.workspace = name
      case .unread(.opened(let place, _)) where state.unread.worktree == place:
        if let project = state.project(of: place) { state.sessionList.path = [.project(project)] }
      default: break
      }
      if let gone = state.sessionList.path.firstIndex(where: { !state.lists($0) }) {
        state.sessionList.path.removeSubrange(gone...)
      }
      return .none
    }
  }
}

extension ProjectsFeature.State {
  fileprivate func project(of place: MacWorktree) -> ListPlace? {
    macs[id: place.mac]?.snapshot?.repositories
      .first { $0.worktrees.contains { $0.id == place.worktree } }
      .map { ListPlace(mac: place.mac, project: $0.id) }
  }

  fileprivate func lists(_ page: ListPage) -> Bool {
    guard case .project(let place) = page else { return true }
    guard let mac = macs[id: place.mac], !mac.isForgotten else { return false }
    return mac.snapshot?.repositories.contains { $0.id == place.project } == true
  }
}
