import ComposableArchitecture
import Foundation

@testable import KageMobileKit

@MainActor
final class PhoneWithMac {
  let mac: ScriptedMac
  let screens = RecordedScreens()
  let clock = TestClock()
  let store: StoreOf<MacConnectionFeature>
  private let actions = LockIsolated(0)

  init(holdsKeys: Bool = false, snapshot: MacSnapshot? = .studio()) {
    let mac = ScriptedMac(holdsKeys: holdsKeys)
    self.mac = mac
    store = Store(initialState: MacConnectionFeature.State(mac: .studio(), snapshot: snapshot)) {
      [actions] in
      Reduce { _, _ in
        actions.withValue { $0 += 1 }
        return .none
      }
      MacConnectionFeature()
    } withDependencies: { [screens, clock] in
      $0.continuousClock = clock
      $0.deviceKeys = mac.keys
      $0.macLink = mac.client
      $0.terminalScreens = screens.client
    }
  }

  nonisolated deinit {}

  var state: MacConnectionFeature.State { store.withState { $0 } }
  var shown: [SessionFrame] { screens.shown(on: state.id) }
  var status: ConnectionStatus? { ConnectionStatus(state) }
  var session: SessionContent { SessionContent(state) }

  func settle() async { await Settled.after { mac.calls + actions.value } }

  func send(_ action: MacConnectionFeature.Action) async {
    store.send(action)
    await settle()
  }

  func theMac(_ step: (ScriptedMac) -> Void) async {
    step(mac)
    await settle()
  }

  func wait(_ duration: Duration) async {
    await clock.advance(by: duration)
    await settle()
  }

  func connect(answering snapshot: MacSnapshot = .studio()) async {
    await send(.onScreenChanged(true))
    await theMac { $0.accept() }
    await theMac { $0.answer(.success(snapshot.answer)) }
  }

  func dropAndClose() async { await theMac { $0.end() } }
}
