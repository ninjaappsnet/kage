import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Security
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct AppFeatureTests {
  @Test
  func withoutAMacTheAppPairsAndThenListsItAlsoAfterItWasClosedAndOpenedAgain() async throws {
    let keychain = MemoryMacsKeychain()
    let first = App(keychain)
    #expect(first.state.root == .locked)
    await first.send(.scenePhaseChanged(.active))
    #expect(first.state.root == .pairing)

    let mac = PairedMac.studio()
    await first.pair(mac)
    #expect(first.state.root == .projects)
    #expect(first.state.pairing == nil)
    #expect(first.names == ["Studio"])
    #expect(first.mac.attempts == 1)

    let second = App(keychain)
    await second.send(.scenePhaseChanged(.active))
    #expect(second.state.root == .projects)
    #expect(!second.state.isAddingMac, "the pairing sheet covers the projects of a Mac paired before")
    #expect(second.names == ["Studio"])
    #expect(second.state.projects.macs.map(\.mac) == first.state.projects.macs.map(\.mac))
    #expect(second.mac.attempts == 1)
    #expect(second.mac.endpoints == [mac.endpoint])
  }

  @Test
  func anotherMacIsAddedBesideTheFirstAndTheSameMacPairedAgainStaysOne() async throws {
    let app = App(MemoryMacsKeychain())
    await app.send(.scenePhaseChanged(.active))
    await app.pair(.studio("Studio"))
    let first = try #require(app.state.projects.macs.first?.mac)

    await app.send(.projects(.addMacTapped))
    #expect(app.state.isAddingMac)
    await app.send(.addingMacChanged(false))
    #expect(!app.state.isAddingMac)
    await app.send(.projects(.addMacTapped))
    await app.pair(.studio("mini"))
    #expect(!app.state.isAddingMac)
    #expect(app.names == ["Studio", "mini"])

    await app.send(.projects(.addMacTapped))
    await app.pair(.studio("Studio", address: "192.0.2.9"))
    #expect(app.names == ["Studio", "mini"])
    let again = try #require(app.state.projects.macs.first?.mac)
    #expect(again.id == first.id)
    #expect(again.endpoint.addresses == ["192.0.2.9"])
    #expect(try app.list.macs().map(\.macName) == ["Studio", "mini"])
  }

  @Test
  func forgettingTheLastMacGoesBackToPairingAndItStaysForgotten() async throws {
    let keychain = MemoryMacsKeychain()
    let app = App(keychain)
    await app.send(.scenePhaseChanged(.active))
    await app.pair(.studio())
    let id = try #require(app.state.projects.macs.first?.id)
    await app.send(.projects(.forgetTapped(id)))
    await app.send(.projects(.alert(.presented(.forgetConfirmed(id)))))
    app.typing.accept()
    await app.settle()
    #expect(app.typing.requests == [.forgetThisDevice])
    app.typing.answerRun(.success(.carriedOut))
    await app.settle()
    #expect(app.state.root == .pairing)
    #expect(app.state.pairing?.step == .scanning)

    let again = App(keychain)
    await again.send(.scenePhaseChanged(.active))
    #expect(again.state.root == .pairing)
    #expect(again.names.isEmpty)
  }

  @Test
  func theAppConnectsWhileItIsOnScreenAndAnInactiveSceneChangesNothing() async throws {
    let keychain = MemoryMacsKeychain()
    _ = try PairedMacList(keychain: keychain.client, service: App.service).add(.studio())
    let app = App(keychain)
    await app.send(.scenePhaseChanged(.inactive))
    #expect(app.mac.attempts == 0)
    await app.send(.scenePhaseChanged(.active))
    #expect(app.mac.attempts == 1)
    await app.theMac { $0.accept() }
    await app.send(.scenePhaseChanged(.inactive))
    #expect(!app.mac.isToldToClose)
    await app.send(.scenePhaseChanged(.background))
    #expect(app.mac.isToldToClose)
    await app.theMac { $0.end() }
    await app.send(.scenePhaseChanged(.inactive))
    #expect(app.mac.attempts == 1)
    await app.send(.scenePhaseChanged(.active))
    #expect(app.mac.attempts == 2)
  }

  @Test
  func aListTheKeychainDoesNotGiveUpIsReadAgainAndNeverWrittenOver() async throws {
    let keychain = MemoryMacsKeychain()
    _ = try PairedMacList(keychain: keychain.client, service: App.service).add(.studio())
    let items = keychain.items
    keychain.fail(with: .keychain(errSecInteractionNotAllowed))
    let app = App(keychain)
    await app.send(.scenePhaseChanged(.active))
    #expect(app.state.root == .unreadable)
    await app.send(.readAgainTapped)
    #expect(app.state.root == .unreadable)
    #expect(keychain.items == items)
    keychain.fail(with: nil)
    await app.send(.scenePhaseChanged(.active))
    #expect(app.state.root == .projects)
    #expect(app.names == ["Studio"])
  }

  @Test
  func theListIsOneItemReadableOnlyOnThisDeviceWhileItIsUnlocked() throws {
    let keychain = MemoryMacsKeychain()
    let list = PairedMacList(keychain: keychain.client, service: "test")
    let studio = try list.add(.studio("Studio"))
    let mini = try list.add(.studio("mini"))
    #expect(keychain.items.map(\.accessibility) == [kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String])
    #expect(try list.macs() == [studio, mini])
    try list.remove(studio.id)
    #expect(try list.macs() == [mini])
    try list.remove(mini.id)
    #expect(keychain.items.isEmpty)
  }

  @Test
  func aStoredListThatCannotBeDecodedCountsAsEmptyAndPairingReplacesIt() throws {
    let keychain = MemoryMacsKeychain()
    keychain.put(
      DeviceKeychainItem(
        service: "test", account: PairedMacList.account, data: Data("not a list".utf8),
        accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String))
    let list = PairedMacList(keychain: keychain.client, service: "test")
    #expect(try list.macs().isEmpty)
    let mac = try list.add(.studio())
    #expect(try list.macs() == [mac])
    #expect(keychain.items.count == 1)
  }

  @Test
  func theLiveListIsAThisDeviceOnlyKeychainItemThatIsAddedChangedAndDeleted() throws {
    #expect(PairedMacList.liveValue.service == PairedMacList.liveService)
    let service = "net.ninjaapps.kage.mobile.tests.\(UUID().uuidString)"
    defer { LiveKeychainItems.delete(service: service) }
    let list = PairedMacList(keychain: PairedMacList.liveValue.keychain, service: service)
    #expect(try list.macs().isEmpty)
    let studio = try list.add(.studio("Studio"))
    let mini = try list.add(.studio("mini"))
    #expect(try list.macs() == [studio, mini])
    let items = try LiveKeychainItems.all(service: service)
    #expect(items.map(\.accessibility) == [kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String])
    #expect(items.map(\.synchronizable) == [false])
    try list.remove(studio.id)
    #expect(try list.macs() == [mini])
    try list.remove(mini.id)
    #expect(try LiveKeychainItems.all(service: service).isEmpty)
    try list.remove(mini.id)
  }
}

@MainActor
private final class App {
  static let service = "test"

  let mac = ScriptedMac()
  let typing = ScriptedTyping(ScriptedMac.deviceKeys)
  let list: PairedMacList
  let store: StoreOf<AppFeature>
  private let clock = TestClock()
  private let pairingAnswer = LockIsolated(Data())
  private let actions = LockIsolated(0)

  init(_ keychain: MemoryMacsKeychain) {
    let (mac, typing, list) = (mac, typing, PairedMacList(keychain: keychain.client, service: Self.service))
    self.list = list
    store = Store(initialState: AppFeature.State(deviceName: "Contract iPhone")) { [actions] in
      Reduce { _, _ in
        actions.withValue { $0 += 1 }
        return .none
      }
      AppFeature()
    } withDependencies: { [pairingAnswer, clock] in
      $0.biometrics = ScriptedBiometrics.granting
      $0.pairedMacList = list
      $0.deviceKeys = DeviceKeysClient(keys: { ScriptedMac.deviceKeys })
      $0.macLink = MacLinkClient(open: { endpoint, key in
        if key.publicKey == ScriptedMac.deviceKeys.typing.signingKey.publicKey {
          return try await typing.open(endpoint, key)
        }
        return try await mac.clientWithoutKeys.open(endpoint, key)
      })
      $0.uuid = .incrementing
      $0.terminalScreens = RecordedScreens().client
      $0.macConnection = MacConnectionClient(
        run: { _, _, _ in KageSSHOutput(exitStatus: 0, output: pairingAnswer.value) },
        authenticate: { _, _ in throw KageSSHError.notAccepted })
      $0.continuousClock = clock
      $0.date = .constant(Date(timeIntervalSince1970: 1_799_999_900))
    }
  }

  nonisolated deinit {}

  var state: AppFeature.State { store.withState { $0 } }
  var names: [String] { ProjectsContent(state.projects.shownMacs).macs.map(\.name) }

  func settle() async { await Settled.after { mac.calls + typing.calls + actions.value } }

  func send(_ action: AppFeature.Action) async {
    store.send(action)
    await settle()
  }

  func theMac(_ step: (ScriptedMac) -> Void) async {
    step(mac)
    await settle()
  }

  func pair(_ paired: PairedMac) async {
    pairingAnswer.setValue(MacSnapshot(machineName: paired.macName, repositories: []).answer.output)
    let invite = DevicePairingInvite(
      id: paired.id, key: P256.Signing.PrivateKey().rawRepresentation, macName: paired.macName,
      user: paired.endpoint.user, port: paired.endpoint.port, addresses: paired.endpoint.addresses,
      hostKeys: paired.endpoint.hostKeys, expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    await send(.pairing(.inviteScanned(invite.text)))
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await settle()
  }
}
