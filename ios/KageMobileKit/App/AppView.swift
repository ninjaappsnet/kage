import ComposableArchitecture
import SwiftUI

struct AppView<Screen: View>: View {
  @Bindable private var store: StoreOf<AppFeature>
  private let screen: (PairedMac.ID) -> Screen

  init(store: StoreOf<AppFeature>, @ViewBuilder screen: @escaping (PairedMac.ID) -> Screen) {
    self.store = store
    self.screen = screen
  }

  var body: some View {
    switch store.root {
    case .opening:
      ProgressView()
    case .unreadable:
      ContentUnavailableView {
        Label("Couldn't Read Your Macs", systemImage: "exclamationmark.triangle")
      } description: {
        Text("This device's Keychain didn't answer.")
      } actions: {
        Button("Try Again") { store.send(.readAgainTapped) }
          .buttonStyle(.borderedProminent)
          .help("Read the list of Macs again")
      }
    case .pairing:
      if let pairing = store.scope(state: \.pairing, action: \.pairing) { PairingView(store: pairing) }
    case .projects:
      projects
        .sheet(isPresented: $store.isAddingMac.sending(\.addingMacChanged)) {
          if let pairing = store.scope(state: \.pairing, action: \.pairing) { PairingView(store: pairing) }
        }
    }
  }

  private var projects: some View {
    NavigationSplitView {
      ProjectsView(store: store.scope(state: \.projects, action: \.projects))
    } detail: {
      if let mac = store.projects.openTab?.mac,
        let connection = store.scope(state: \.projects.macs[id: mac], action: \.projects.macs[id: mac])
      {
        SessionView(store: connection) { screen(mac).id(store.projects.openTab) }
      } else {
        ContentUnavailableView("No Session Open", systemImage: "terminal", description: Text("Choose a tab."))
      }
    }
  }
}
