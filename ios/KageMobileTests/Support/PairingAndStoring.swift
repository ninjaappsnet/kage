import ComposableArchitecture
import Testing

@testable import KageMobileKit

/// Pairing by itself, with the storing that the whole app does for it.
struct PairingAndStoring: Reducer {
  let list: PairedMacList

  func reduce(
    into state: inout PairingFeature.State, action: PairingFeature.Action
  ) -> Effect<PairingFeature.Action> {
    if case .delegate(.paired(let mac, _)) = action {
      #expect(throws: Never.self) { try list.add(mac) }
    }
    return PairingFeature().reduce(into: &state, action: action)
  }
}
