import ComposableArchitecture
import KageMobileKit
import SwiftUI

@main
struct KageMobileApp: App {
  @MainActor static let store = AppFeature.store(deviceName: UIDevice.current.name)

  var body: some Scene {
    WindowGroup {
      Self.content(Self.store)
        .task { await Self.deliverDebugInput() }
    }
  }

  @MainActor
  static func content(_ store: StoreOf<AppFeature>) -> some View {
    RootView(store: store)
  }

  @MainActor
  private static func deliverDebugInput() async {
    #if DEBUG
      DebugPairingInvite.deliver(to: store)
      await DebugOpenTab.deliver(to: store)
      await FilesDebugLaunch.deliver(to: store)
      await TabsDebugLaunch.deliver(to: store)
      await DebugUnlockTyping.deliver(to: store)
      await NewsDebugLaunch.deliver(to: store)
      await ChatDebugLaunch.deliver(to: store)
      await NamedFilesDebugLaunch.deliver(to: store)
    #endif
  }
}
