import ComposableArchitecture
import KageMobileKit
import SwiftUI

@main
struct KageMobileApp: App {
  @MainActor static let store = Store(initialState: PairingFeature.State(deviceName: UIDevice.current.name)) {
    PairingFeature()
  }

  var body: some Scene {
    WindowGroup {
      PairingView(store: Self.store)
        .task { Self.deliverDebugInvite() }
    }
  }

  @MainActor
  private static func deliverDebugInvite() {
    #if DEBUG
      DebugPairingInvite.deliver(to: store)
    #endif
  }
}
