import ComposableArchitecture

/// Opens the file browser over the projects, tells it how its Mac's connection goes, and closes it with the Mac.
struct FilesPresenter: Reducer {
  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    CombineReducers {
      Reduce { state, action in
        if case .filesTapped(let worktree) = action { state.files = FilesFeature.State(worktree) }
        return .none
      }
      Reduce { state, _ in
        guard let files = state.files else { return .none }
        guard let mac = state.macs[id: files.worktree.mac], !mac.isForgotten else {
          state.files = nil
          return .none
        }
        let connection = FilesFeature.Connection(link: mac.link, status: ConnectionStatus(mac))
        guard connection != files.connection else { return .none }
        return .send(.files(.presented(.connectionChanged(connection))))
      }
    }
    .ifLet(\.$files, action: \.files) { FilesFeature() }
  }
}
