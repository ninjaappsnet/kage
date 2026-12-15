import ComposableArchitecture
import SwiftUI

/// What the rows and menus of the tabs ask for.
@MainActor
struct TabCommands {
  var accounts: (PairedMac.ID) -> [MacSnapshot.ClaudeAccount]?
  var newTab: (PairedMac.ID, String, NewTabKind) -> Void
  var start: (ProjectsFeature.OpenTab) -> Void
  var close: (ProjectsFeature.OpenTab) -> Void

  init(_ store: StoreOf<ProjectsFeature>) {
    accounts = { store.macs[id: $0]?.snapshot?.claudeAccounts }
    newTab = { store.send(.tabs(.newTapped($0, worktree: $1, $2))) }
    start = { store.send(.tabs(.startTapped($0))) }
    close = { store.send(.tabs(.closeTapped($0))) }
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
