#if DEBUG
  import ComposableArchitecture
  import Foundation
  import KageMobileKit

  enum DebugPairingInvite {
    static let environmentKey = "KageDebugPairingInvite"

    @MainActor
    static func deliver(to store: StoreOf<AppFeature>) {
      guard let text = ProcessInfo.processInfo.environment[environmentKey], !text.isEmpty else { return }
      store.send(.pairAnotherMacTapped)
      store.send(.pairing(.inviteScanned(text)))
    }
  }
#endif
