#if DEBUG
  import ComposableArchitecture
  import Foundation
  import KageMobileKit

  enum DebugPairingInvite {
    static let environmentKey = "KageDebugPairingInvite"

    @MainActor
    static func deliver(to store: StoreOf<PairingFeature>) {
      guard let text = ProcessInfo.processInfo.environment[environmentKey], !text.isEmpty else { return }
      store.send(.inviteScanned(text))
    }
  }
#endif
