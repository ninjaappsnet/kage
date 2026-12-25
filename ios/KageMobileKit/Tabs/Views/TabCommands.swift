import ComposableArchitecture
import SwiftUI

/// What the rows and menus of the sessions and projects ask for, and what the rows ask about.
@MainActor
struct TabCommands {
  var accounts: (PairedMac.ID) -> [MacSnapshot.ClaudeAccount]?
  var newConversation: (MacWorktree) -> Void
  var showFiles: (FilesFeature.Worktree) -> Void
  var newTab: (PairedMac.ID, String, NewTabKind) -> Void
  var start: (ProjectsFeature.OpenTab) -> Void
  var close: (ProjectsFeature.OpenTab) -> Void
  var showPullRequest: (MacWorktree) -> Void
  var pullRequestFailed: (MacWorktree) -> Bool
  var isMarked: (MacWorktree) -> Bool
  var open: (ProjectsFeature.OpenTab) -> Void
  var showsSubagents: (SubagentsRow) -> Bool
  var toggleSubagents: (SubagentsRow) -> Void

  init(_ store: StoreOf<ProjectsFeature>) {
    accounts = { store.macs[id: $0]?.snapshot?.claudeAccounts }
    newConversation = { store.send(.chatStart(.newTapped($0))) }
    showFiles = { store.send(.filesTapped($0)) }
    newTab = { store.send(.tabs(.newTapped($0, worktree: $1, $2))) }
    start = { store.send(.tabs(.startTapped($0))) }
    close = { store.send(.tabs(.closeTapped($0))) }
    showPullRequest = { store.send(.pullRequests(.shownChanged($0))) }
    pullRequestFailed = { store.pullRequests.hasProblem($0) }
    isMarked = { store.unread.worktree == $0 }
    open = { store.send(.tabOpened($0)) }
    showsSubagents = { store.sessionList.openSubagents.contains($0) }
    toggleSubagents = { store.send(.sessionList(.subagentsTapped($0)), animation: .default) }
  }
}

extension EnvironmentValues {
  @Entry var tabCommands: TabCommands?
}

extension View {
  func tabCommands(_ store: StoreOf<ProjectsFeature>) -> some View {
    environment(\.tabCommands, TabCommands(store))
  }
}
