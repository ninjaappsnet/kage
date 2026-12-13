#if DEBUG
  import ComposableArchitecture
  import Foundation
  import KageMobileKit

  enum DebugOpenTab {
    static let environmentKey = "KageDebugOpenTab"

    @MainActor
    static func deliver(to store: StoreOf<AppFeature>) async {
      guard let tab = ProcessInfo.processInfo.environment[environmentKey], !tab.isEmpty else { return }
      await AppFeature.openTab(tab, in: store)
    }
  }
#endif
