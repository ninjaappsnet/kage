import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct PairingFlowTests {
  @Test(.timeLimit(.minutes(2)))
  func theAppPairsShowsTheCodeTheMacExpectsAndThenListsTheMacsProjects() async throws {
    let mac = try KageE2E()
    let inviteText = try await mac.openPairingWindow()
    let invite = try #require(DevicePairingInvite(text: inviteText))
    let keyStore = DeviceKeyStore(service: "net.ninjaapps.kage.mobile.tests.\(UUID().uuidString)")
    defer { LiveKeychainItems.delete(service: keyStore.service) }
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let store = Self.store(keys: keyStore, list: list)

    _ = try await pair(store, with: mac, invite: inviteText, keys: keyStore)
    #expect(
      try list.macs().map(\.endpoint) == [
        MacEndpoint(
          addresses: invite.addresses, port: invite.port, user: invite.user,
          hostKeys: invite.hostKeys)
      ])

    await store.send(.startOverTapped)
    await store.send(.inviteScanned(inviteText))
    await store.receive(\.pairingFailed, timeout: .seconds(30))
    #expect(!store.state.step.isShowingCode)
    await store.send(.startOverTapped)
  }

  @Test(.timeLimit(.minutes(2)))
  func aPhoneThatIsAlreadyPairedPairsAgainThroughANewWindowAndStaysOneDevice() async throws {
    let mac = try KageE2E()
    let keyStore = DeviceKeyStore(service: "net.ninjaapps.kage.mobile.tests.\(UUID().uuidString)")
    defer { LiveKeychainItems.delete(service: keyStore.service) }
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let store = Self.store(keys: keyStore, list: list)

    let keys = try await pair(store, with: mac, invite: try await mac.openPairingWindow(), keys: keyStore)
    let devices = try mac.deviceIDs(withViewKey: keys.view.deviceKey)
    #expect(devices.count == 1)
    await store.send(.startOverTapped)

    let again = try await pair(store, with: mac, invite: try await mac.openPairingWindow(), keys: keyStore)
    #expect(again.view.deviceKey == keys.view.deviceKey)
    #expect(try mac.deviceIDs(withViewKey: keys.view.deviceKey) == devices)
    #expect(try list.macs().map(\.macName) == ["Contract Mac"])
    await store.send(.startOverTapped)
  }

  @Test(.timeLimit(.minutes(2)))
  func aPhoneThatForgotItsOnlyMacPairsWithNewKeysAndNeverUsesTheOldOnes() async throws {
    let mac = try KageE2E()
    let keyStore = DeviceKeyStore(service: "net.ninjaapps.kage.mobile.tests.\(UUID().uuidString)")
    defer { LiveKeychainItems.delete(service: keyStore.service) }
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let store = Self.store(keys: keyStore, list: list)

    let old = try await pair(store, with: mac, invite: try await mac.openPairingWindow(), keys: keyStore)
    try list.remove(try #require(try list.macs().first).id)
    await store.send(.startOverTapped)

    let logBefore = mac.sshdLog.count
    let new = try await pair(store, with: mac, invite: try await mac.openPairingWindow(), keys: keyStore)
    #expect(new.view.deviceKey != old.view.deviceKey)
    #expect(new.typing.deviceKey != old.typing.deviceKey)
    #expect(try mac.deviceIDs(withViewKey: new.view.deviceKey).count == 1)
    #expect(mac.timesAccepted(old.view.publicKey, since: logBefore) == 0)
    #expect(mac.timesAccepted(new.view.publicKey, since: logBefore) == 1)
    #expect(try list.macs().map(\.macName) == ["Contract Mac"])
    await store.send(.startOverTapped)
  }

  private func pair(
    _ store: TestStoreOf<PairingFeature>, with mac: KageE2E, invite inviteText: String,
    keys keyStore: DeviceKeyStore
  ) async throws -> DeviceKeys {
    let invite = try #require(DevicePairingInvite(text: inviteText))
    let pairingKey = try P256.Signing.PrivateKey(rawRepresentation: invite.key).publicKey
    let logBefore = mac.sshdLog.count
    await store.send(.inviteScanned(inviteText))
    await store.receive(\.requestAnswered, timeout: .seconds(30))
    let keys = try keyStore.keys()
    let expected = DevicePairingCode.code(
      pairingID: invite.id, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    #expect(store.state.step == .showingCode(expected))

    let requestAndTwoChecks = 3
    let keptChecking = await mac.waitUntilAccepted(
      pairingKey, times: requestAndTwoChecks, within: 15)
    #expect(keptChecking, "the phone stopped checking whether the code was typed")
    let answer = keptChecking ? try await mac.typeCodeAtMac(expected) : "not typed"
    guard answer == "added" else {
      await store.send(.startOverTapped)
      throw MacProblem(reason: "the Mac didn't add the phone (\(answer)): \(mac.reasonTheMacGave)")
    }

    await store.receive(\.macConfirmed, timeout: .seconds(30))
    await store.receive(\.delegate)
    guard case .paired(let snapshot) = store.state.step else {
      throw MacProblem(reason: "not paired: \(store.state.step)")
    }
    #expect(snapshot.machineName == "Contract Mac")
    #expect(snapshot.repositories.map(\.name) == ["app", "notes"])
    #expect(mac.timesAccepted(keys.view.publicKey, since: logBefore) == 1)
    #expect(mac.timesAccepted(keys.typing.publicKey, since: logBefore) == 0)
    return keys
  }

  private static func store(keys: DeviceKeyStore, list: PairedMacList) -> TestStoreOf<PairingFeature> {
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingAndStoring(list: list)
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { try keys.keys() }, freshKeys: { try keys.freshKeys() })
      $0.macConnection = .liveValue
      $0.pairedMacList = list
      $0.continuousClock = ImmediateClock()
      $0.date = DateGenerator { Date() }
    }
    store.exhaustivity = .off
    return store
  }

  @Test
  func noCodeIsShownWhenTheMacRefusesTheRequest() async throws {
    let mac = try KageE2E()
    let inviteText = try await mac.openPairingWindow()
    let invite = try #require(DevicePairingInvite(text: inviteText))
    let endpoint = MacEndpoint(
      addresses: invite.addresses, port: invite.port, user: invite.user, hostKeys: invite.hostKeys)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    for index in 1...5 {
      let other = DevicePairingRequest(
        name: "Other \(index)", view: DeviceKey(publicKey: P256.Signing.PrivateKey().publicKey),
        typing: DeviceKey(publicKey: P256.Signing.PrivateKey().publicKey))
      let answer = try await KageSSH.run(other.command, on: endpoint, key: pairingKey, permit: SendPermit())
      #expect(answer.exitStatus == 0, "request \(index) was refused")
    }
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = .liveValue
      $0.continuousClock = TestClock()
      $0.date = DateGenerator { Date() }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(inviteText))
    await store.receive(\.pairingFailed, timeout: .seconds(30))
    #expect(!store.state.step.isShowingCode)
    guard case .failed = store.state.step else {
      Issue.record("not failed: \(store.state.step)")
      return
    }
  }

  @Test
  func aRefusedRequestShowsNoCodeAndTheRequestIsTheOneTheMacParses() async throws {
    let pairing = P256.Signing.PrivateKey()
    let invite = DevicePairingInvite(
      id: UUID(), key: pairing.rawRepresentation, macName: "Studio", user: "someone", port: 22,
      addresses: ["127.0.0.1"], hostKeys: [String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)],
      expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let keys = SoftwareDeviceKeys.make()
    let sent = LockIsolated<[String]>([])
    let store = TestStore(
      initialState: PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { keys })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = MacConnectionClient(
        run: { command, _, key, _ in
          sent.withValue { $0.append(command) }
          #expect(key.publicKey == NIOSSHPrivateKey(p256Key: pairing).publicKey)
          return KageSSHOutput(exitStatus: 65, output: Data())
        },
        authenticate: { _, _, _ in }
      )
      $0.continuousClock = TestClock()
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.pairingFailed)
    #expect(!store.state.step.isShowingCode)
    #expect(
      sent.value == [
        DevicePairingRequest(name: "Contract iPhone", view: keys.view.deviceKey, typing: keys.typing.deviceKey).command
      ])
  }
}

extension DeviceKeysClient {
  init(keys: @escaping @Sendable () async throws -> DeviceKeys) { self.init(keys: keys, freshKeys: keys) }

  init(
    keys: @escaping @Sendable () async throws -> DeviceKeys,
    freshKeys: @escaping @Sendable () async throws -> DeviceKeys
  ) {
    self.init(keys: keys, freshKeys: freshKeys, unlocked: { _ in try await keys() })
  }
}

enum SoftwareDeviceKeys {
  static func make() -> DeviceKeys {
    DeviceKeys(view: key(), typing: key())
  }

  private static func key() -> EnclaveKey {
    let key = P256.Signing.PrivateKey()
    return EnclaveKey(wrappedBlob: Data(), signingKey: NIOSSHPrivateKey(p256Key: key), publicKey: key.publicKey)
  }
}

extension PairingFeature.State.Step {
  var isShowingCode: Bool {
    if case .showingCode = self { return true }
    return false
  }
}
