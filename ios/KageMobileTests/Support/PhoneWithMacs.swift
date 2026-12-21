import ComposableArchitecture
import Foundation
import Synchronization

@testable import KageMobileKit

@MainActor
final class PhoneWithMacs {
  let macs: [PairedMac.ID: ScriptedMac]
  let screens = RecordedScreens()
  let clock = TestClock()
  let store: StoreOf<ProjectsFeature>
  private let actions = LockIsolated(0)

  init(_ paired: [PairedMac], listed: [PairedMac]? = nil, list: PairedMacList) {
    let macs = Dictionary(uniqueKeysWithValues: paired.map { ($0.id, ScriptedMac()) })
    let byAddress = Dictionary(uniqueKeysWithValues: paired.map { ($0.endpoint.hostKeys, macs[$0.id]) })
    self.macs = macs
    store = Store(initialState: ProjectsFeature.State()) { [actions] in
      Reduce { _, _ in
        actions.withValue { $0 += 1 }
        return .none
      }
      ProjectsFeature()
    } withDependencies: { [screens, clock] in
      $0.continuousClock = clock
      $0.uuid = .incrementing
      $0.deviceKeys = DeviceKeysClient(keys: { ScriptedMac.deviceKeys })
      $0.macLink = MacLinkClient(open: { endpoint, key in
        guard let mac = byAddress[endpoint.hostKeys] ?? nil else { throw KageSSHError.unreachable }
        return try await mac.clientWithoutKeys.open(endpoint, key)
      })
      $0.terminalScreens = screens.client
      $0.pairedMacList = list
    }
    store.send(.macsRead(listed ?? paired))
  }

  nonisolated deinit {}

  var state: ProjectsFeature.State { store.withState { $0 } }

  func settle() async {
    await Settled.after { macs.values.reduce(actions.value) { $0 + $1.calls } }
  }

  func send(_ action: ProjectsFeature.Action) async {
    store.send(action)
    await settle()
  }

  func theMac(_ mac: PairedMac, _ step: (ScriptedMac) -> Void) async {
    if let mac = macs[mac.id] { step(mac) }
    await settle()
  }

  func wait(_ duration: Duration) async {
    await clock.advance(by: duration)
    await settle()
  }

  func connect(_ mac: PairedMac, answering snapshot: MacSnapshot) async {
    await theMac(mac) { $0.accept() }
    await theMac(mac) { $0.answer(.success(snapshot.answer)) }
  }
}
