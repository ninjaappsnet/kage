import ComposableArchitecture
import Foundation
import NIOSSH

@testable import KageMobileKit

/// The whole app pairing with a made-up Mac, and what cuts a pairing off. A cut-off can be sent right behind an action
/// of the app's own, before the effect that action started has begun.
@MainActor
final class CutOffPhone {
  enum CutOff {
    case appLeft
    case sheetClosed
    case startOver

    fileprivate var action: AppFeature.Action {
      switch self {
      case .appLeft: .scenePhaseChanged(.background)
      case .sheetClosed: .addingMacChanged(false)
      case .startOver: .pairing(.startOverTapped)
      }
    }
  }

  /// What a pairing asked and made.
  struct Traces: Equatable {
    var mac: PairingMac.Asked
    var keysMade: Int
  }

  private final class Watch {
    var cutsBehind: (isWanted: (AppFeature.Action) -> Bool, cutOff: CutOff)?
    var atTheCut: Traces?
    var actions = 0
    var failures: [String] = []
  }

  private struct Watched: Reducer {
    let watch: Watch
    let traces: () -> Traces
    private let app = AppFeature()

    init(_ watch: Watch, traces: @escaping () -> Traces) {
      (self.watch, self.traces) = (watch, traces)
    }

    func reduce(into state: inout AppFeature.State, action: AppFeature.Action) -> Effect<AppFeature.Action> {
      let effect = app.reduce(into: &state, action: action)
      watch.actions += 1
      if case .failed(let message) = state.pairing?.step { watch.failures.append(message) }
      guard let cut = watch.cutsBehind, cut.isWanted(action) else { return effect }
      (watch.cutsBehind, watch.atTheCut) = (nil, traces())
      return effect.merge(with: .send(cut.cutOff.action))
    }
  }

  static let windowEnds = Date(timeIntervalSince1970: 1_800_000_000)

  let mac: PairingMac
  let list: PairedMacList
  private let biometrics: ScriptedBiometrics
  private let macsKeychain = MemoryMacsKeychain()
  private let enclave: RecordingEnclave
  private let keys: DeviceKeyStore
  private let clock = TestClock()
  private let watch = Watch()
  private let duringTheWrite = LockIsolated<(@MainActor @Sendable () -> Void)?>(nil)
  let store: StoreOf<AppFeature>

  /// With `connection` the app asks over that one instead of the made-up Mac's.
  init(
    hasMac: Bool, pairingWith mac: PairingMac = PairingMac("laptop"), over connection: MacConnectionClient? = nil,
    unlocking biometrics: ScriptedBiometrics = ScriptedBiometrics()
  ) throws {
    (self.mac, self.biometrics) = (mac, biometrics)
    let enclave = RecordingEnclave()
    let keys = DeviceKeyStore(factory: enclave.factory, keychain: MemoryKeychain().client, service: "test")
    var macs = macsKeychain.client
    macs.add = Self.writing(macs.add, then: duringTheWrite)
    macs.update = Self.writing(macs.update, then: duringTheWrite)
    let list = PairedMacList(keychain: macs, service: "test")
    if hasMac { _ = try list.add(.studio()) }
    (self.enclave, self.keys, self.list) = (enclave, keys, list)
    let connection = connection ?? mac.client
    store = Store(initialState: AppFeature.State(deviceName: "Contract iPhone")) { [watch, mac] in
      Watched(watch) { Traces(mac: mac.asked, keysMade: enclave.madeWith.count) }
    } withDependencies: { [biometrics, clock] in
      $0.biometrics = biometrics.client
      $0.continuousClock = clock
      $0.date = .constant(Self.windowEnds.addingTimeInterval(-100))
      $0.deviceKeys = DeviceKeysClient(
        keys: { try keys.keys() }, freshKeys: { try keys.freshKeys() },
        unlocked: { try keys.keys(context: $0.context) })
      $0.macLink = ScriptedMac().clientWithoutKeys
      $0.pairedMacList = list
      $0.terminalScreens = RecordedScreens().client
      $0.macConnection = connection
    }
  }

  nonisolated deinit {}

  private nonisolated static func writing(
    _ write: @escaping @Sendable (DeviceKeychainItem) throws -> Void,
    then during: LockIsolated<(@MainActor @Sendable () -> Void)?>
  ) -> @Sendable (DeviceKeychainItem) throws -> Void {
    { item in
      try write(item)
      let step = during.withValue { step in
        defer { step = nil }
        return step
      }
      if let step { MainActor.assumeIsolated { step() } }
    }
  }

  var state: AppFeature.State { store.withState { $0 } }
  var traces: Traces { Traces(mac: mac.asked, keysMade: enclave.madeWith.count) }
  /// What was asked and made until the pairing was cut off.
  var atTheCut: Traces? { watch.atTheCut }
  var failures: [String] { watch.failures }
  var listed: [String] { state.projects.macs.map(\.mac.macName) }

  var digits: String? {
    guard case .showingCode(let code) = state.pairing?.step else { return nil }
    return code
  }

  /// The digits a Mac works out for the keys this device has now.
  func digitsOfTheKeys(for invite: DevicePairingInvite) throws -> String {
    let keys = try keys.keys()
    return DevicePairingCode.code(pairingID: invite.id, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
  }

  func settle() async {
    await Settled.after {
      let asked = mac.asked
      return watch.actions + biometrics.asked + asked.connections + asked.commands
    }
  }

  func send(_ action: AppFeature.Action) async {
    store.send(action)
    await settle()
  }

  func opens() async {
    await send(.scenePhaseChanged(.active))
    biometrics.succeed()
    await settle()
  }

  func leaves() async { await send(CutOff.appLeft.action) }

  /// The sheet that adds a Mac to those there are.
  func opensTheSheet() async { await send(.projects(.addMacTapped)) }

  func scans(_ invite: DevicePairingInvite) async { await send(.pairing(.inviteScanned(invite.text))) }

  /// Time for one more look at the Mac.
  func waitsForALook() async {
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await settle()
  }

  func cut(_ cutOff: CutOff) {
    watch.atTheCut = traces
    store.send(cutOff.action)
  }

  func cut(_ cutOff: CutOff, behind isWanted: @escaping (AppFeature.Action) -> Bool) {
    watch.cutsBehind = (isWanted, cutOff)
  }

  func whileTheMacIsStored(_ step: @escaping @MainActor @Sendable () -> Void) { duringTheWrite.setValue(step) }

  func theMacCannotBeStored() { macsKeychain.fail(with: .accessControl) }

  /// Returns in the turn in which the action was sent.
  func sendNow(_ action: AppFeature.Action) { store.send(action) }
}
