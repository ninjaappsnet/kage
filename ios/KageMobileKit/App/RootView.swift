import ComposableArchitecture
import SwiftUI

/// All the app shows. It tells the store when the app comes on screen and when it leaves it.
public struct RootView: View {
  @Environment(\.scenePhase) private var scenePhase
  private let store: StoreOf<AppFeature>

  public init(store: StoreOf<AppFeature>) { self.store = store }

  public var body: some View {
    AppView(store: store) { MacScreenView(mac: $0) }
      .background { UseWatching { store.send(.projects(.typing(.used))) } }
      .background {
        ContentCover(isUp: scenePhase != .active || !store.lock.isOpen, isLocked: !store.lock.isOpen) {
          LockView(store: store.scope(state: \.lock, action: \.lock))
        }
      }
      .onChange(of: scenePhase, initial: true) { _, phase in store.send(.scenePhaseChanged(phase)) }
  }
}
