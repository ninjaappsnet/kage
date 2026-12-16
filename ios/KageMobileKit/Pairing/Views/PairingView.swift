import ComposableArchitecture
import SwiftUI

public struct PairingView: View {
  let store: StoreOf<PairingFeature>

  public init(store: StoreOf<PairingFeature>) {
    self.store = store
  }

  public var body: some View {
    let screen = PairingScreen(store.step)
    NavigationStack {
      content(screen.content)
        .navigationTitle(screen.title)
    }
  }

  @ViewBuilder
  private func content(_ content: PairingScreen.Content) -> some View {
    switch content {
    case .scanner:
      ScanInviteView { store.send(.inviteScanned($0)) }
    case .asking(let message):
      ProgressView(message)
    case .code(let code):
      PairingCodeView(content: code) { store.send(.startOverTapped) }
    case .projects(let projects):
      MacProjectsView(content: projects)
    case .problem(let title, let message):
      ContentUnavailableView {
        Label(title, systemImage: "exclamationmark.triangle")
      } description: {
        Text(message)
      } actions: {
        Button("Start Over") { store.send(.startOverTapped) }
          .buttonStyle(.borderedProminent)
          .help("Scan a new pairing code")
      }
    }
  }
}
