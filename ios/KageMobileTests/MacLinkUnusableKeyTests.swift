import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension MacLinkTests {
  @Test(.timeLimit(.minutes(1)))
  @MainActor
  func aKeyThatCannotSignStopsTheConnectionAndAnotherIsOpenedOnlyWhenTheUserAsks() async throws {
    let mac = try KageE2E()
    let watched = try WatchedMac(mac)
    let key = try EnclaveKey.unableToSign()
    try mac.authorize(key.publicKey, command: "true")
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: watched.port, user: mac.user, hostKeys: [try mac.hostKey])
    let paired = PairedMac(id: UUID(), macName: "Contract Mac", endpoint: endpoint, pairedAt: .distantPast)
    let opened = LockIsolated(0)
    let clock = ManualClock()
    let store = Store(initialState: MacConnectionFeature.State(mac: paired)) {
      MacConnectionFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.deviceKeys = DeviceKeysClient(keys: { DeviceKeys(view: key, typing: key) })
      $0.macLink = MacLinkClient(open: { endpoint, key in
        opened.withValue { $0 += 1 }
        return try await MacLinkClient.liveValue.open(endpoint, key)
      })
    }

    store.send(.onScreenChanged(true))
    #expect(await Self.settledPhase(of: store) == .stopped(.keyUnusable))
    let reason = ConnectionStatus(store.withState { $0 })?.text
    #expect(reason == KageSSHError.keyUnusable.localizedDescription)
    #expect(reason?.contains("Try Again") == true)
    try await mac.anotherConnectionEnds()
    #expect(await watched.connectionsEnded(1))
    #expect(clock.advance(by: .seconds(120)) == 0, "something waits to connect again")
    #expect(store.withState(\.phase) == .stopped(.keyUnusable))
    #expect(opened.value == 1)

    store.send(.tryAgainTapped)
    #expect(await Self.settledPhase(of: store) == .stopped(.keyUnusable))
    #expect(opened.value == 2)
    #expect(await watched.connectionsEnded(2))
  }

  @MainActor
  private static func settledPhase(of store: StoreOf<MacConnectionFeature>) async -> MacConnectionFeature.Phase? {
    for await phase in store.publisher.phase.values where phase != .connecting { return phase }
    return nil
  }
}
