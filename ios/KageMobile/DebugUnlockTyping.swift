#if DEBUG
  import ComposableArchitecture
  import Foundation
  import KageMobileKit

  enum DebugUnlockTyping {
    static let environmentKey = "KageDebugUnlockTyping"

    @MainActor
    static func deliver(to store: StoreOf<AppFeature>) async {
      guard ProcessInfo.processInfo.environment[environmentKey] != nil else { return }
      await AppFeature.unlockTyping(in: store)
    }
  }
#endif
