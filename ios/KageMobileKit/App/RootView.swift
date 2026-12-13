import ComposableArchitecture
import SwiftUI

/// All the app shows. It tells the store when the app comes on screen and when it leaves it.
public struct RootView: View {
  @Environment(\.scenePhase) private var scenePhase
  private let store: StoreOf<AppFeature>

  public init(store: StoreOf<AppFeature>) { self.store = store }

  public var body: some View {
    AppView(store: store) { MacScreenView(mac: $0) }
      .onChange(of: scenePhase, initial: true) { _, phase in store.send(.scenePhaseChanged(phase)) }
  }
}
