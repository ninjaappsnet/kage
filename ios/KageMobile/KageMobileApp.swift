import ComposableArchitecture
import KageMobileKit
import SwiftUI

@main
struct KageMobileApp: App {
  @MainActor static let store = SampleLaunch.store(deviceName: "Sample") ?? AppFeature.store(deviceName: UIDevice.current.name)
  @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate

  var body: some Scene {
    WindowGroup {
      if !isTesting {
        Self.content(Self.store)
          .task { await Self.deliverDebugInput() }
      }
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
      await NewsDebugLaunch.deliver(to: store)
      await ChatDebugLaunch.deliver(to: store)
      await NamedFilesDebugLaunch.deliver(to: store)
      await PushDebugLaunch.deliver(to: store)
    #endif
  }
}
