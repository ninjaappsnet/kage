import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension MacLinkTests {
  @Test(.timeLimit(.minutes(1)))
  @MainActor
  func aKeyThatCannotSignStopsTheConnectionAndAnotherIsOpenedOnlyWhenTheUserAsks() async throws {
    let mac = try KageE2E()
    let key = try EnclaveKey.unableToSign()
    try mac.authorize(key.publicKey, command: "true")
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    let paired = PairedMac(id: UUID(), macName: "Contract Mac", endpoint: endpoint, pairedAt: .distantPast)
    let opened = LockIsolated(0)
    let clock = TestClock()
    let logBefore = mac.sshdLog.count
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
    await clock.advance(by: .seconds(120))
    #expect(store.withState(\.phase) == .stopped(.keyUnusable))
    #expect(opened.value == 1)
    #expect(await Self.connectionsEnded(1, at: mac, since: logBefore))

    store.send(.tryAgainTapped)
    #expect(await Self.settledPhase(of: store) == .stopped(.keyUnusable))
    #expect(opened.value == 2)
    #expect(await Self.connectionsEnded(2, at: mac, since: logBefore))
  }

  @MainActor
  private static func settledPhase(of store: StoreOf<MacConnectionFeature>) async -> MacConnectionFeature.Phase? {
    for await phase in store.publisher.phase.values where phase != .connecting { return phase }
    return nil
  }

  private static func connectionsEnded(_ count: Int, at mac: KageE2E, since offset: Int) async -> Bool {
    await mac.waitForSSHDLog(within: 5) { KageE2E.connectionsEnded(in: $0.dropFirst(offset)) == count }
  }
}
