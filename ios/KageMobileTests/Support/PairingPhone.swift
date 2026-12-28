import ComposableArchitecture
import CryptoKit
import Foundation

@testable import KageMobileKit

/// The app without a Mac, pairing with one that confirms when the test says so.
@MainActor
final class PairingPhone {
  private struct Script {
    var requests = 0
    var checks = 0
    var isConfirmed = false
    var keysFail = false
    var signatureFails = false
  }

  let biometrics = ScriptedBiometrics()
  let invite: String
  private let store: StoreOf<AppFeature>
  private let clock = TestClock()
  private let script = LockIsolated(Script())
  private let actions = LockIsolated(0)

  init() {
    invite =
      DevicePairingInvite(
        id: UUID(), key: P256.Signing.PrivateKey().rawRepresentation, macName: "Studio", user: "someone", port: 22,
        addresses: ["192.0.2.1"], hostKeys: ["ssh-ed25519 AAAA"], expiresAt: Date(timeIntervalSince1970: 1_800_000_000)
      ).text
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    store = Store(initialState: AppFeature.State(deviceName: "Contract iPhone")) { [actions] in
      Reduce { _, _ in
        actions.withValue { $0 += 1 }
        return .none
      }
      AppFeature()
    } withDependencies: { [biometrics, clock, script] in
      $0.biometrics = biometrics.client
      $0.continuousClock = clock
      $0.date = .constant(Date(timeIntervalSince1970: 1_799_999_900))
      $0.deviceKeys = DeviceKeysClient(keys: {
        guard !script.value.keysFail else { throw DeviceKeyStoreError.accessControl }
        return ScriptedMac.deviceKeys
      })
      $0.macLink = ScriptedMac().clientWithoutKeys
      $0.pairedMacList = list
      $0.terminalScreens = RecordedScreens().client
      $0.macConnection = MacConnectionClient(
        run: { command, _, _, _ in
          guard command == DeviceGateRequest.snapshot.command else {
            script.withValue { $0.requests += 1 }
            return KageSSHOutput(exitStatus: 0, output: Data())
          }
          guard !script.value.signatureFails else { throw KageSSHError.keyUnusable }
          return MacSnapshot.studio().answer
        },
        authenticate: { _, _, _ in
          script.withValue { $0.checks += 1 }
          if script.value.isConfirmed { throw KageSSHError.notAccepted }
        })
    }
  }

  nonisolated deinit {}

  var state: AppFeature.State { store.withState { $0 } }
  var requests: Int { script.value.requests }
  var checks: Int { script.value.checks }

  func confirmAtTheMac() { script.withValue { $0.isConfirmed = true } }
  func keysFail(_ fail: Bool) { script.withValue { $0.keysFail = fail } }
  func signatureFails(_ fails: Bool) { script.withValue { $0.signatureFails = fails } }

  private func settle() async {
    await Settled.after { actions.value + biometrics.asked + script.value.requests + script.value.checks }
  }

  func send(_ action: AppFeature.Action) async {
    store.send(action)
    await settle()
  }

  func after(_ step: () -> Void) async {
    step()
    await settle()
  }

  func pass(_ duration: Duration) async {
    await clock.advance(by: duration)
    await settle()
  }

  func opensWithFaceID() async {
    await send(.scenePhaseChanged(.active))
    await after { biometrics.succeed() }
  }

  func leaves() async {
    await send(.scenePhaseChanged(.inactive))
    await send(.scenePhaseChanged(.background))
  }
}
