import ComposableArchitecture
import Foundation
import Sharing
import SupacodeSettingsShared

/// Files of a host open in tabs on this Mac: at most one tab per file, beside the
/// host's own tabs, which go on running behind them.
extension RemoteKageFeature {
  @CasePathable
  enum FileTabAction: Equatable {
    case open(RemoteKageSelection, URL)
    case show(RemoteKageSelection, RemoteKageFileTab.ID)
    case close(RemoteKageSelection, RemoteKageFileTab.ID)
    case closeAnswered(RemoteKageFileTabClose.Answer)
    case saveEnded(RemoteKageSelection, RemoteKageFileTab.ID, isSaved: Bool)
  }

  /// Runs after the main reducer, so showing a host tab puts it before any file.
  func reduceFileTabs(_ action: Action, _ state: inout State) -> Effect<Action> {
    switch action {
    case .selectTab(let selection, _), .newTab(let selection, _), .newTabWithClaudeAccount(let selection, _):
      state.fileTabs[selection]?.showHostTab()
      return .none
    case .task, .hostsFileChanged:
      forgetFileTabsOfRemovedHosts(&state)
      followEditedHosts(state)
      return .none
    case .settings(.removeButtonTapped(let hostID)):
      warnOfUnsavedFiles(on: hostID, &state)
      return .none
    case .fileTabs(let action):
      return fileTab(action, &state)
    default:
      return .none
    }
  }

  private func fileTab(_ action: FileTabAction, _ state: inout State) -> Effect<Action> {
    @Dependency(RemoteKageFileContents.self) var contents
    switch action {
    case .open(let selection, let url):
      if let open = state.fileTabs[selection]?.tab(for: url) {
        state.fileTabs[selection]?.bringToFront(open.id)
        return .none
      }
      guard let host = state.host(selection.hostID) else { return .none }
      @Dependency(\.uuid) var uuid
      let tab = RemoteKageFileTab(id: uuid(), fileURL: url)
      contents.open(tab, on: host, cliPath: state.snapshot(for: host.id)?.cliPath)
      state.fileTabs[selection, default: RemoteKageFileTabs()].add(tab)
      return .none

    case .show(let selection, let id):
      state.fileTabs[selection]?.bringToFront(id)
      return .none

    case .close(let selection, let id):
      guard let tab = state.fileTabs[selection]?.tabs.first(where: { $0.id == id }) else { return .none }
      @Shared(.settingsFile) var settingsFile
      let discardsUnsavedWork = contents.isDirty(id)
      guard discardsUnsavedWork || settingsFile.global.confirmCloseTab == .always else {
        return closeFileTab(selection, id, &state)
      }
      state.pendingFileTabClose = RemoteKageFileTabClose(
        selection: selection, tab: tab, discardsUnsavedWork: discardsUnsavedWork)
      return .none

    case .closeAnswered(let answer):
      guard let pending = state.pendingFileTabClose else { return .none }
      state.pendingFileTabClose = nil
      switch answer {
      case .cancel:
        return .none
      case .close:
        return closeFileTab(pending.selection, pending.tab.id, &state)
      case .saveAndClose:
        return .run { send in
          let isSaved = await contents.save(pending.tab.id)
          await send(.fileTabs(.saveEnded(pending.selection, pending.tab.id, isSaved: isSaved)))
        }
      }

    case .saveEnded(let selection, let id, let isSaved):
      guard isSaved, !contents.isDirty(id) else {
        state.fileTabs[selection]?.bringToFront(id)
        return .none
      }
      return closeFileTab(selection, id, &state)
    }
  }

  private func closeFileTab(
    _ selection: RemoteKageSelection, _ id: RemoteKageFileTab.ID, _ state: inout State
  ) -> Effect<Action> {
    @Dependency(RemoteKageFileContents.self) var contents
    contents.close(id)
    let wasInFront = state.fileTabs[selection]?.frontID == id
    state.fileTabs[selection]?.remove(id)
    guard wasInFront, state.fileTabs[selection]?.frontID == nil,
      let tabID = RemoteKageWorktreeDetail.selectedTabID(
        in: state.worktree(for: selection)?.tabs ?? [], stored: state.selectedTabByWorktree[selection])
    else { return .none }
    return .send(.selectTab(selection, tabID: tabID))
  }

  private func followEditedHosts(_ state: State) {
    @Dependency(RemoteKageFileContents.self) var contents
    for (selection, fileTabs) in state.fileTabs {
      guard let host = state.host(selection.hostID) else { continue }
      let cliPath = state.snapshot(for: host.id)?.cliPath
      for tab in fileTabs.tabs { contents.follow(host, cliPath: cliPath, in: tab.id) }
    }
  }

  private func warnOfUnsavedFiles(on hostID: RemoteKageHost.ID, _ state: inout State) {
    @Dependency(RemoteKageFileContents.self) var contents
    let names = state.fileTabs.filter { $0.key.hostID == hostID }.values
      .flatMap(\.tabs).filter { contents.isDirty($0.id) }.map(\.name).sorted()
    guard !names.isEmpty, let message = state.settings.alert?.message else { return }
    state.settings.alert?.message =
      message + TextState(" Unsaved edits in \(names.formatted(.list(type: .and))) are discarded.")
  }

  private func forgetFileTabsOfRemovedHosts(_ state: inout State) {
    @Dependency(RemoteKageFileContents.self) var contents
    for (selection, fileTabs) in state.fileTabs where state.host(selection.hostID) == nil {
      for tab in fileTabs.tabs { contents.close(tab.id) }
      state.fileTabs[selection] = nil
    }
    if let pending = state.pendingFileTabClose, state.host(pending.selection.hostID) == nil {
      state.pendingFileTabClose = nil
    }
  }
}
