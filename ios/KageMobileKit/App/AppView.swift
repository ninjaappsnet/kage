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
    ZStack { content }
      .alert($store.scope(state: \.shownAlert, action: \.projects.alert))
  }

  @ViewBuilder private var content: some View {
    switch store.root {
    case .locked:
      Color.clear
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
          if let pairing = store.scope(state: \.pairing, action: \.pairing) {
            PairingView(store: pairing)
              .alert($store.scope(state: \.projects.alertOverNews, action: \.projects.alert))
          }
        }
    }
  }

  private var projects: some View {
    NavigationSplitView {
      #if DEBUG
        if ProjectListPrototype.isOn {
          ProjectListPrototype(store: store.scope(state: \.projects, action: \.projects))
        } else {
          ProjectsView(store: store.scope(state: \.projects, action: \.projects))
        }
      #else
        ProjectsView(store: store.scope(state: \.projects, action: \.projects))
      #endif
    } detail: {
      if let tab = store.projects.openTab,
        let connection = store.scope(state: \.projects.macs[id: tab.mac], action: \.projects.macs[id: tab.mac])
      {
        let projects = store.scope(state: \.projects, action: \.projects)
        if connection.state.face(of: tab.tab) == .chat {
          ChatView(store: connection, projects: projects, tab: tab)
            .id(tab)
        } else {
          SessionView(store: connection, projects: projects, tab: tab) { screen(tab.mac) }
        }
      } else {
        ContentUnavailableView("No Session Open", systemImage: "terminal", description: Text("Choose a session."))
      }
    }
  }
}
