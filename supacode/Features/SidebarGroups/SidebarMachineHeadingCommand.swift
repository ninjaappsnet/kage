import ComposableArchitecture
import Foundation

/// What a machine heading's Home button and add menu offer. On This Mac they
/// run the same flows as the toolbar and File menu.
enum SidebarMachineHeadingCommand: CaseIterable, Sendable {
  case addFolder
  case cloneRepository
  case homeTerminal

  var thisMacAction: RepositoriesFeature.Action {
    switch self {
    case .addFolder: .setOpenPanelPresented(true)
    case .cloneRepository: .requestCloneRepository
    case .homeTerminal: .openHomeTerminal
    }
  }
}

/// Runs a heading's commands on its machine.
struct SidebarMachineHeadingCommands {
  let perform: (SidebarMachineHeadingCommand) -> Void

  static func thisMac(_ store: StoreOf<RepositoriesFeature>) -> Self {
    Self { store.send($0.thisMacAction) }
  }

  static func remoteHost(_ hostID: RemoteKageHost.ID, _ store: StoreOf<RemoteKageFeature>) -> Self {
    Self { store.send(.repositoryOperations(.headingCommand(hostID, $0))) }
  }
}
