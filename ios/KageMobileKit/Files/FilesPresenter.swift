import ComposableArchitecture

/// Opens the file browser over the projects, and what Claude names over the chat that names it.
struct FilesPresenter: Reducer {
  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    CombineReducers {
      Reduce { state, action in
        switch action {
        case .filesTapped(let worktree): state.files = FilesFeature.State(worktree)
        case .namedFileTapped(let file) where state.showsChat(of: file.tab): state.named = FilesFeature.State(file)
        default: break
        }
        if let named = state.named, named.tab.map(state.showsChat) != true { state.named = nil }
        return .none
      }
      ShownFiles(files: \.files, action: \.files)
      ShownFiles(files: \.named, action: \.named)
    }
    .ifLet(\.$files, action: \.files) { FilesFeature() }
    .ifLet(\.$named, action: \.named) { FilesFeature() }
  }
}

/// Tells open files how their Mac's connection goes, and closes them with the Mac.
private struct ShownFiles: Reducer {
  let files: WritableKeyPath<ProjectsFeature.State, FilesFeature.State?> & Sendable
  let action: CaseKeyPath<ProjectsFeature.Action, PresentationAction<FilesFeature.Action>> & Sendable

  func reduce(
    into state: inout ProjectsFeature.State, action: ProjectsFeature.Action
  ) -> Effect<ProjectsFeature.Action> {
    guard let shown = state[keyPath: files] else { return .none }
    guard let mac = state.macs[id: shown.mac], !mac.isForgotten else {
      state[keyPath: files] = nil
      return .none
    }
    let connection = FilesFeature.Connection(link: mac.link, status: ConnectionStatus(mac))
    guard connection != shown.connection else { return .none }
    return .send(self.action(.presented(.connectionChanged(connection))))
  }
}
