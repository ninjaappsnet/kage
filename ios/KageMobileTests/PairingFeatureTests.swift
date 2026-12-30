import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Security
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct PairingFeatureTests {
  private typealias Failure = PairingFeature.Failure

  @Test
  func theFlowPairsWithAMacThatAnswersLikeKageOverRealSSH() async throws {
    let mac = try KageE2E()
    let watched = try WatchedMac(mac)
    let pairing = P256.Signing.PrivateKey()
    let recorded = mac.folder.appending(path: "pair-request-\(UUID().uuidString)")
    try mac.authorize(pairing.publicKey, command: "echo $SSH_ORIGINAL_COMMAND > \(recorded.path)")
    let invite = DevicePairingInvite(
      id: UUID(), key: pairing.rawRepresentation, macName: "Fake", user: mac.user, port: watched.port,
      addresses: ["127.0.0.1"], hostKeys: [try mac.hostKey], expiresAt: Date().addingTimeInterval(300))
    let keys = SoftwareDeviceKeys.make()
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    try await mac.anotherConnectionEnds()
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingAndStoring(list: list)
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { keys })
      $0.macConnection = .liveValue
      $0.pairedMacList = list
      $0.continuousClock = ImmediateClock()
      $0.date = DateGenerator { Date() }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered, timeout: .seconds(30))
    let sent = try String(contentsOf: recorded, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let request = try DevicePairingRequest.parse(sent).get()
    #expect(
      request == DevicePairingRequest(name: "Contract iPhone", view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    )
    #expect(
      store.state.step
        == .showingCode(DevicePairingCode.code(pairingID: invite.id, view: request.view, typing: request.typing)))

    let probed = await watched.logs(within: 30) { log in
      log.components(separatedBy: "Accepted publickey").count - 1 >= 4
    }
    #expect(probed, "the phone didn't keep checking its pairing key while waiting")
    #expect(store.state.step.isShowingCode)

    try mac.authorize(keys.view.publicKey, command: "cat \(mac.folder.appending(path: "snapshot.json").path)")
    try mac.revoke(pairing.publicKey)
    await store.receive(\.macConfirmed, timeout: .seconds(30))
    await store.receive(\.delegate)
    let since = watched.log
    #expect(since.components(separatedBy: "Connection closed by authenticating user").count - 1 <= 1)
    #expect(!since.contains("penalty"))
    guard case .paired(let snapshot) = store.state.step else {
      Issue.record("not paired: \(store.state.step)")
      return
    }
    #expect(snapshot.machineName == "Contract Mac")
    #expect(snapshot.repositories.map(\.name) == ["app", "notes"])
    #expect(try list.macs().map(\.macName) == ["Contract Mac"])
    let screen = PairingScreen(store.state.step)
    #expect(screen.title == "Contract Mac")
    #expect(Self.rows(on: screen).map(\.name) == ["app", "notes"])
  }

  @Test
  func thePhoneWaitsWhileItsPairingKeyStillWorksAndOnlyThenUsesItsViewKey() async throws {
    let invite = Self.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    let keys = SoftwareDeviceKeys.make()
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let probes = LockIsolated(0)
    let snapshotAsks = LockIsolated(0)
    let clock = TestClock()
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { keys })
      $0.macConnection = MacConnectionClient(
        run: { command, _, key, _ in
          guard command == "kage1 snapshot" else { return KageSSHOutput(exitStatus: 0, output: Data()) }
          #expect(key.publicKey == keys.view.signingKey.publicKey)
          snapshotAsks.withValue { $0 += 1 }
          return KageSSHOutput(exitStatus: 0, output: Data(#"{"machineName":"Studio","repositories":[]}"#.utf8))
        },
        authenticate: { _, key, _ in
          #expect(key.publicKey == pairingKey.publicKey)
          let probe = probes.withValue { count in
            count += 1
            return count
          }
          if probe > 1 { throw KageSSHError.notAccepted }
        }
      )
      $0.pairedMacList = list
      $0.continuousClock = clock
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    #expect(probes.value == 1)
    #expect(snapshotAsks.value == 0)
    #expect(store.state.step.isShowingCode)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.macConfirmed)
    await store.receive(\.delegate)
    #expect(probes.value == 2)
    #expect(snapshotAsks.value == 1)
    #expect(store.state.step == .paired(MacSnapshot(machineName: "Studio", repositories: [])))
  }

  @Test
  func withoutAMacEachPairingMakesNewKeysOnceAndUsesThemToTheEnd() async throws {
    let phone = try PhoneWithKeys()
    let old = try phone.keys.keys()
    let first = try await phone.pair()
    #expect(!first.isSent(of: old))
    #expect(first.isSent(of: try phone.keys.keys()))
    #expect(first.snapshotKey == (try phone.keys.keys().view.signingKey.publicKey))

    try phone.forgetEveryMac()
    let second = try await phone.pair()
    #expect(second.view != first.view)
    #expect(second.typing != first.typing)
    #expect(second.snapshotKey == (try phone.keys.keys().view.signingKey.publicKey))
  }

  @Test
  func startingOverWithoutAMacMakesNewKeysAgain() async throws {
    let phone = try PhoneWithKeys()
    let first = try await phone.ask()
    let second = try await phone.ask()
    #expect(second.view != first.view)
    #expect(second.isSent(of: try phone.keys.keys()))
  }

  @Test
  func theKeysStayWhileAMacIsPairedOrTheListOfMacsCannotBeRead() async throws {
    let phone = try PhoneWithKeys()
    let old = try phone.keys.keys()
    _ = try phone.list.add(.studio("mini"))
    #expect(try await phone.ask().isSent(of: old))
    phone.listKeychain.fail(with: .keychain(errSecInteractionNotAllowed))
    #expect(try await phone.ask().isSent(of: old))
    phone.listKeychain.fail(with: nil)
    try phone.forgetEveryMac()
    phone.listKeychain.fail(with: .keychain(errSecInteractionNotAllowed))
    #expect(try await phone.ask().isSent(of: old))
  }

  @Test
  func whatIsSaidAboutAKeyThatCannotBeUsedTellsWhatHelps() {
    for message in [KageSSHError.keyUnusable.localizedDescription, Failure.keyUnusable.localizedDescription] {
      #expect(message.contains("Face ID or Touch ID"))
      #expect(message.contains("forget every Mac on this device"))
    }
  }

  @Test
  func pairingEndsWhenTheWindowClosesWithoutAddingThisPhone() async throws {
    let invite = Self.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let clock = TestClock()
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = MacConnectionClient(
        run: { command, _, _, _ in
          guard command == "kage1 snapshot" else { return KageSSHOutput(exitStatus: 0, output: Data()) }
          throw KageSSHError.notAccepted
        },
        authenticate: { _, _, _ in throw KageSSHError.notAccepted }
      )
      $0.continuousClock = clock
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.pairingFailed)
    #expect(store.state.step == .failed(PairingFeature.Failure.windowClosed.localizedDescription))
  }

  @Test
  func aKeyThisDeviceCannotUseAfterTheMacPairedIsSaidWithTheWayToPairAgain() async throws {
    let invite = Self.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let clock = TestClock()
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = MacConnectionClient(
        run: { command, _, _, _ in
          guard command == "kage1 snapshot" else { return KageSSHOutput(exitStatus: 0, output: Data()) }
          throw KageSSHError.keyUnusable
        },
        authenticate: { _, _, _ in throw KageSSHError.notAccepted }
      )
      $0.continuousClock = clock
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.pairingFailed)
    #expect(store.state.step == .failed(PairingFeature.Failure.keyUnusable.localizedDescription))
  }

  @Test
  func thePhoneStopsWaitingForAnUnreachableMacOnceThePairingWindowHasExpired() async throws {
    let now = LockIsolated(Date(timeIntervalSince1970: 1_799_999_999))
    let invite = Self.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let clock = TestClock()
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = MacConnectionClient(
        run: { _, _, _, _ in KageSSHOutput(exitStatus: 0, output: Data()) },
        authenticate: { _, _, _ in throw KageSSHError.unreachable }
      )
      $0.continuousClock = clock
      $0.date = DateGenerator { now.value }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    #expect(store.state.step.isShowingCode)
    now.setValue(Date(timeIntervalSince1970: 1_800_000_001))
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.pairingFailed)
    #expect(store.state.step == .failed(PairingFeature.Failure.windowClosed.localizedDescription))
  }

  @Test
  func authenticatingRunsNoCommandAndAnUnknownKeyIsNotAccepted() async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    let ran = mac.folder.appending(path: "ran-\(UUID().uuidString)")
    try mac.authorize(key.publicKey, command: "touch \(ran.path)")
    let endpoint = MacEndpoint(
      addresses: ["192.0.2.1", "127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])

    try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    #expect(mac.sshdLog.contains(KageE2E.fingerprint(key.publicKey)))
    #expect(!FileManager.default.fileExists(atPath: ran.path))
    await #expect(throws: KageSSHError.notAccepted) {
      try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
  }

  @Test
  func aMacWithAnotherIdentityEndsPairingAndSaysSo() async throws {
    let invite = Self.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = MacConnectionClient(
        run: { _, _, _, _ in throw KageSSHError.hostIdentityChanged },
        authenticate: { _, _, _ in throw KageSSHError.hostIdentityChanged }
      )
      $0.continuousClock = TestClock()
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.pairingFailed)
    #expect(store.state.step == .failed(KageSSHError.hostIdentityChanged.localizedDescription))
  }

  @Test
  func textThatIsNotAnInviteIsRefusedWithoutConnecting() async {
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }

    await store.send(.inviteScanned("https://example.com")) {
      $0.step = .failed(PairingFeature.Failure.notAnInvite.localizedDescription)
    }
    await store.send(.startOverTapped) { $0.step = .scanning }
  }

  @Test(arguments: ["123456", "012340", "000000"])
  func theCodeScreenShowsEveryDigitTheMacExpects(code: String) {
    let screen = PairingScreen(.showingCode(code))
    guard case .code(let shown) = screen.content else {
      Issue.record("no code on \(screen)")
      return
    }
    #expect(screen.title == "Pair with a Mac")
    #expect(shown.digits == "\(code.prefix(3)) \(code.suffix(3))")
    #expect(shown.digits.filter(\.isNumber) == code)
    #expect(shown.spokenDigits.split(separator: " ").joined() == code)
    #expect(shown.prompt == "Type this code on your Mac:")
    #expect(shown.waiting == "Waiting for your Mac…")
  }

  @Test
  func thePairedScreenShowsTheMacsNameAndEveryProjectWithItsBranches() throws {
    let snapshot = try MacSnapshot.decode(
      Data(
        #"""
        {"machineName": "Studio", "repositories": [
          {"id": "/a", "name": "app", "worktrees": [
            {"id": "/a/1", "name": "Login page", "branch": "login"}, {"id": "/a/2", "name": "main"}]},
          {"id": "/n", "name": "notes", "worktrees": []}]}
        """#.utf8))
    let screen = PairingScreen(.paired(snapshot))

    #expect(screen.title == "Studio")
    #expect(
      Self.rows(on: screen) == [
        MacProjectsContent.Row(id: "/a", name: "app", branches: "login · main"),
        MacProjectsContent.Row(id: "/n", name: "notes", branches: ""),
      ])
  }

  @Test
  func theOtherScreensSayWhatIsGoingOn() {
    let empty = MacSnapshot(machineName: "Studio", repositories: [])
    #expect(
      PairingScreen(.paired(empty)).content == .projects(MacProjectsContent(empty)))
    #expect(MacProjectsContent(empty).list == .empty("No projects on this Mac yet."))
    #expect(PairingScreen(.scanning).content == .scanner)
    #expect(PairingScreen(.sendingRequest).content == .asking("Asking your Mac…"))
    #expect(PairingScreen(.failed("why")).content == .problem(title: "Couldn't Pair", message: "why"))
    #expect(
      [.scanning, .sendingRequest, .failed("why")].map { PairingScreen($0).title }
        == Array(repeating: "Pair with a Mac", count: 3))
  }

  private static func rows(on screen: PairingScreen) -> [MacProjectsContent.Row] {
    guard case .projects(let projects) = screen.content, case .rows(let rows) = projects.list else { return [] }
    return rows
  }

  fileprivate static func invite(expiresAt: Date) -> DevicePairingInvite {
    DevicePairingInvite(
      id: UUID(), key: P256.Signing.PrivateKey().rawRepresentation, macName: "Studio", user: "someone", port: 22,
      addresses: ["127.0.0.1"], hostKeys: [String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)],
      expiresAt: expiresAt)
  }
}

@MainActor
private final class PhoneWithKeys {
  struct Sent {
    var view: DeviceKey
    var typing: DeviceKey
    var snapshotKey: NIOSSHPublicKey?

    func isSent(of keys: DeviceKeys) -> Bool { view == keys.view.deviceKey && typing == keys.typing.deviceKey }
  }

  let listKeychain = MemoryMacsKeychain()
  let list: PairedMacList
  let keys: DeviceKeyStore
  private let clock = TestClock()
  private let request = LockIsolated<DevicePairingRequest?>(nil)
  private let snapshotKey = LockIsolated<NIOSSHPublicKey?>(nil)
  private let store: TestStoreOf<PairingFeature>

  init() throws {
    let (list, keys) = (
      PairedMacList(keychain: listKeychain.client, service: "test"),
      DeviceKeyStore(factory: RecordingEnclave().factory, keychain: MemoryKeychain().client, service: "test")
    )
    (self.list, self.keys) = (list, keys)
    store = TestStore(initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)) {
      PairingAndStoring(list: list)
    } withDependencies: { [request, snapshotKey, clock] in
      $0.deviceKeys = DeviceKeysClient(keys: { try keys.keys() }, freshKeys: { try keys.freshKeys() })
      $0.pairedMacList = list
      $0.macConnection = MacConnectionClient(
        run: { command, _, key, _ in
          guard command == DeviceGateRequest.snapshot.command else {
            let sent = try DevicePairingRequest.parse(command).get()
            request.setValue(sent)
            return KageSSHOutput(exitStatus: 0, output: Data())
          }
          snapshotKey.setValue(key.publicKey)
          return KageSSHOutput(exitStatus: 0, output: Data(#"{"machineName":"Studio","repositories":[]}"#.utf8))
        },
        authenticate: { _, _, _ in throw KageSSHError.notAccepted })
      $0.continuousClock = clock
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off
  }

  nonisolated deinit {}

  func ask() async throws -> Sent {
    await store.send(.startOverTapped)
    await store.send(
      .inviteScanned(PairingFeatureTests.invite(expiresAt: Date(timeIntervalSince1970: 1_800_000_000)).text))
    await store.receive(\.requestAnswered)
    let request = try #require(request.value)
    return Sent(view: request.view, typing: request.typing)
  }

  func pair() async throws -> Sent {
    var sent = try await ask()
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.delegate)
    sent.snapshotKey = snapshotKey.value
    return sent
  }

  func forgetEveryMac() throws { for mac in try list.macs() { try list.remove(mac.id) } }
}
