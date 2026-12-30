import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct HostKeyPinningTests {
  @Test
  func aMacWhoseHostKeyIsNotPinnedIsSentNothingAndTheAppGivesUpWithinFiveSeconds() async throws {
    let mac = try KageE2E()
    let watched = try WatchedMac(mac)
    let key = P256.Signing.PrivateKey()
    let ran = mac.folder.appending(path: "ran-\(UUID().uuidString)")
    try mac.authorize(key.publicKey, command: "touch \(ran.path)")
    let impostor = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: watched.port, user: mac.user, hostKeys: [impostor])

    let clock = ContinuousClock()
    let started = clock.now
    var refusal: (any Error)?
    do {
      _ = try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    } catch {
      refusal = error
    }
    let gaveUpAfter = clock.now - started

    #expect(gaveUpAfter < .seconds(5))
    #expect(refusal as? KageSSHError == .hostIdentityChanged)
    #expect(refusal?.localizedDescription.contains("identity changed") == true)
    let left = 5 - Double(gaveUpAfter.components.seconds)
    try await mac.anotherConnectionEnds()
    let closed = await watched.connectionsEnded(1, within: max(left, 0))
    #expect(closed, "the app left the connection open")
    #expect(!mac.sshdLog.contains(KageE2E.fingerprint(key.publicKey)))
    #expect(!watched.log.contains("Accepted publickey"))
    #expect(!FileManager.default.fileExists(atPath: ran.path))
  }

  @Test
  func theMacWithAPinnedHostKeyRunsTheCommand() async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    let ran = mac.folder.appending(path: "ran-\(UUID().uuidString)")
    try mac.authorize(key.publicKey, command: "touch \(ran.path) && echo pinned")
    let other = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [other, try mac.hostKey])

    let output = try await KageSSH.run(
      "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())

    #expect(output == KageSSHOutput(exitStatus: 0, output: Data("pinned\n".utf8)))
    #expect(FileManager.default.fileExists(atPath: ran.path))
    #expect(mac.sshdLog.contains("Accepted publickey for \(mac.user)"))
    #expect(mac.sshdLog.contains(KageE2E.fingerprint(key.publicKey)))
  }

  @Test
  func aKeyTheMacDoesNotKnowIsReportedAsNotAccepted() async throws {
    let mac = try KageE2E()
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    await #expect(throws: KageSSHError.notAccepted) {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aSilentAddressAndOneWithAnotherHostKeyEndWithinFiveSecondsSayingTheIdentityChanged()
    async throws
  {
    let mac = try KageE2E()
    let silent = try LoopbackHost(port: mac.port)
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "true")
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address, "127.0.0.1"], port: silent.port, user: mac.user,
      hostKeys: [Self.otherHostKey])

    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.hostIdentityChanged) {
      try await KageSSH.run("kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    }
    #expect(clock.now - started < Self.limitWithSchedulingSlack)
    #expect(mac.timesAccepted(key.publicKey) == 0)
    await silent.stop()
  }

  @Test(.timeLimit(.minutes(1)), arguments: [[], ["not a host key"], ["ssh-ed25519 AAAA"]])
  func withoutAReadablePinnedHostKeyEveryMacIsRefused(hostKeys: [String]) async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    let ran = mac.folder.appending(path: "ran-\(UUID().uuidString)")
    try mac.authorize(key.publicKey, command: "touch \(ran.path)")
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: hostKeys)

    await #expect(throws: KageSSHError.hostIdentityChanged) {
      try await KageSSH.run("kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    }
    #expect(mac.timesAccepted(key.publicKey) == 0)
    #expect(!FileManager.default.fileExists(atPath: ran.path))
  }

  @Test(.timeLimit(.minutes(1)))
  func aHostWithOnlyKeyTypesKageNeverPinsIsNotTheMacAndIsSentNoUserNameOrKey() async throws {
    let host = try LoopbackHost(
      greeting: SSHGreeting.offering(hostKeyTypes: "rsa-sha2-512,rsa-sha2-256,ssh-rsa"))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: host.port, user: "contract",
      hostKeys: [Self.otherHostKey])

    await #expect(throws: KageSSHError.hostIdentityChanged) {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    let sent = try #require(await host.nextConversation())
    #expect(SSHGreeting.isOnlyVersionAndAlgorithms(sent))
  }

  @Test(.timeLimit(.minutes(1)))
  func aHostThatOffersAPinnableKeyTypeButNeverShowsItsKeyTimesOut() async throws {
    let host = try LoopbackHost(greeting: SSHGreeting.offering(hostKeyTypes: "ssh-ed25519"))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: host.port, user: "contract",
      hostKeys: [Self.otherHostKey])

    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.timedOut) {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    #expect(clock.now - started < Self.limitWithSchedulingSlack)
  }

  enum UnprovenHostKey: CaseIterable {
    case thePinnedKey
    case aKeyOfAnotherTypeThanAgreed
    case aKeyOfATypeKageCannotRead

    func blob(pinned: String) -> Data? {
      switch self {
      case .thePinnedKey: Data(base64Encoded: String(pinned.split(separator: " ")[1]))
      case .aKeyOfAnotherTypeThanAgreed:
        Data(base64Encoded: DeviceKey(publicKey: P256.Signing.PrivateKey().publicKey).blob)
      case .aKeyOfATypeKageCannotRead: SSHGreeting.rsaHostKey()
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: UnprovenHostKey.allCases)
  func aHostThatDoesNotProveThePinnedKeyIsNotTheMac(shown: UnprovenHostKey) async throws {
    let blob = try #require(shown.blob(pinned: Self.otherHostKey))
    let host = try LoopbackHost(greeting: SSHGreeting.showing(hostKey: blob, offering: "ssh-ed25519"))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: host.port, user: "contract", hostKeys: [Self.otherHostKey])

    await #expect(throws: KageSSHError.hostIdentityChanged) {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    let sent = try #require(await host.nextConversation())
    #expect(SSHGreeting.isOnlyVersionAndKeyExchange(sent))
  }

  @Test(.timeLimit(.minutes(1)))
  func aSilentAddressNeitherDelaysTheMacAtAnotherNorKeepsItsConnection() async throws {
    let mac = try KageE2E()
    let silent = try LoopbackHost(port: mac.port)
    let key = P256.Signing.PrivateKey()
    let finish = mac.folder.appending(path: "finish-\(UUID().uuidString)")
    try mac.authorize(
      key.publicKey, command: "until [ -e \(finish.path) ]; do sleep 0.1; done; echo done")
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address, "127.0.0.1"], port: mac.port, user: mac.user,
      hostKeys: [try mac.hostKey])

    let clock = ContinuousClock()
    let started = clock.now
    async let output = KageSSH.run(
      "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    _ = await silent.nextConversation()
    #expect(await mac.waitUntilAccepted(key.publicKey, times: 1, within: 10))
    #expect(clock.now - started < Self.wellWithinTheLimit)
    try Data().write(to: finish)
    #expect(try await output == KageSSHOutput(exitStatus: 0, output: Data("done\n".utf8)))
    await silent.stop()
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [[LoopbackHost.address, "127.0.0.1"], ["127.0.0.1", LoopbackHost.address]])
  func anotherMachineAtOneAddressDoesNotKeepTheAppFromTheMacAtAnother(addresses: [String])
    async throws
  {
    let mac = try KageE2E()
    let stranger = try await FakeMac(port: mac.port)
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "echo pinned")
    let endpoint = MacEndpoint(
      addresses: addresses, port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])

    let clock = ContinuousClock()
    let started = clock.now
    let output = try await KageSSH.run(
      "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    #expect(output == KageSSHOutput(exitStatus: 0, output: Data("pinned\n".utf8)))
    #expect(clock.now - started < Self.wellWithinTheLimit)
    #expect(stranger.logins.isEmpty)
    try await stranger.stop()
  }

  @Test(
    .timeLimit(.minutes(1)), arguments: [["127.0.0.1", "127.0.0.1"], ["localhost", "127.0.0.1"]])
  func aMacThatAnswersAtTwoAddressesIsLoggedInToOnce(addresses: [String]) async throws {
    let mac = try KageE2E()
    let watched = try WatchedMac(mac)
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "echo once")
    let endpoint = MacEndpoint(
      addresses: addresses, port: watched.port, user: mac.user, hostKeys: [try mac.hostKey])

    let output = try await KageSSH.run(
      "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    #expect(output == KageSSHOutput(exitStatus: 0, output: Data("once\n".utf8)))
    try await mac.anotherConnectionEnds()
    let bothEnded = await watched.connectionsEnded(2, within: 10)
    #expect(bothEnded, "the app didn't dial both addresses, or left a connection open")
    #expect(mac.timesAccepted(key.publicKey) == 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func theMacIsFoundAtTheLastOfEightAddressesWithoutWaitingForTheOthers() async throws {
    let mac = try KageE2E()
    let silent = try LoopbackHost(port: mac.port)
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "echo last")
    let endpoint = MacEndpoint(
      addresses: Array(repeating: LoopbackHost.address, count: 7) + ["127.0.0.1"], port: mac.port, user: mac.user,
      hostKeys: [try mac.hostKey])

    let clock = ContinuousClock()
    let started = clock.now
    let output = try? await KageSSH.run(
      "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    #expect(output == KageSSHOutput(exitStatus: 0, output: Data("last\n".utf8)))
    #expect(clock.now - started < Self.wellWithinTheLimit)
    await silent.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatDoesNotAcceptTheKeyIsAskedOnlyOnce() async throws {
    let mac = try await FakeMac(acceptingLogins: false)
    let endpoint = MacEndpoint(
      addresses: Array(repeating: "127.0.0.1", count: 7) + [LoopbackHost.address], port: mac.port, user: "contract",
      hostKeys: [mac.hostKey])

    await #expect(throws: KageSSHError.notAccepted) {
      try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    #expect(mac.logins == ["contract"])
    await #expect(throws: KageSSHError.notAccepted) {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    #expect(mac.logins == ["contract", "contract"])
    try await mac.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func silentAddressesTogetherGetFiveSeconds() async throws {
    let host = try LoopbackHost()
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address, "localhost"], port: host.port, user: "contract",
      hostKeys: [Self.otherHostKey])

    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.timedOut) {
      try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    #expect(clock.now - started < Self.limitWithSchedulingSlack)
  }

  @Test(.timeLimit(.minutes(1)))
  func aLoginMayTakeLongerThanFindingTheMac() async throws {
    let mac = try await FakeMac(answeringLoginsAfter: .seconds(6))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: mac.port, user: "contract", hostKeys: [mac.hostKey])

    try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    #expect(mac.logins == ["contract"])
  }

  @Test(.timeLimit(.minutes(1)))
  func aLoginTheMacNeverAnswersEndsAtItsOwnLimitWhichIsThirtySeconds() async throws {
    let mac = try await FakeMac(answeringLoginsAfter: .seconds(4))
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: mac.port, user: "contract", hostKeys: [mac.hostKey])
    let limits = KageSSH.Limits()
    #expect(limits.find == .seconds(5))
    #expect(limits.login == .seconds(30))

    var short = limits
    short.login = .seconds(1)
    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.timedOut) {
      _ = try await KageSSH.connect(to: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), limits: short)
    }
    #expect(clock.now - started < Self.wellWithinTheLimit)
    #expect(mac.logins == ["contract"])
  }

  @Test(.timeLimit(.minutes(1)))
  func oneConnectionRunsSeveralCommandsAfterASingleLogin() async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "echo $SSH_ORIGINAL_COMMAND")
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])

    let connection = try await KageSSH.connect(to: endpoint, key: NIOSSHPrivateKey(p256Key: key))
    async let first = connection.run("first", permit: .whileConnected)
    async let second = connection.run("second", permit: .whileConnected)
    #expect(try await first.output == Data("first\n".utf8))
    #expect(try await second.output == Data("second\n".utf8))
    #expect(try await connection.run("third", permit: .whileConnected).output == Data("third\n".utf8))
    connection.close()
    #expect(mac.timesAccepted(key.publicKey) == 1)
    await #expect(throws: KageSSHError.closed) { try await connection.run("too late", permit: .whileConnected) }
  }

  @Test(.timeLimit(.minutes(1)))
  func addressesWhereNothingListensAreReportedAsUnreachableAtOnce() async throws {
    let port = try { try LoopbackHost().port }()
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1", LoopbackHost.address], port: port, user: "contract", hostKeys: [Self.otherHostKey])
    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.unreachable) {
      try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    #expect(clock.now - started < Self.wellWithinTheLimit)
  }

  @Test(.timeLimit(.minutes(1)))
  func cancellingWhileLookingForTheMacEndsTheAttemptAndItsConnections() async throws {
    let silent = try LoopbackHost()
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: silent.port, user: "contract",
      hostKeys: [Self.otherHostKey])

    let attempt = Task {
      try await KageSSH.run(
        "kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), permit: SendPermit())
    }
    await silent.nextArrival()
    let clock = ContinuousClock()
    let cancelled = clock.now
    attempt.cancel()
    await #expect(throws: CancellationError.self) { try await attempt.value }
    _ = await silent.nextConversation()
    #expect(clock.now - cancelled < Self.wellWithinTheLimit)
  }

  @Test(.timeLimit(.minutes(1)))
  func cancellingWhileACommandRunsEndsItsConnection() async throws {
    let mac = try KageE2E()
    let watched = try WatchedMac(mac)
    let key = P256.Signing.PrivateKey()
    let running = mac.folder.appending(path: "running-\(UUID().uuidString)")
    let finish = mac.folder.appending(path: "finish-\(UUID().uuidString)")
    try mac.authorize(
      key.publicKey, command: "touch \(running.path); until [ -e \(finish.path) ]; do sleep 0.1; done")
    defer { try? Data().write(to: finish) }
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: watched.port, user: mac.user, hostKeys: [try mac.hostKey])

    let attempt = Task {
      try await KageSSH.run("kage1 snapshot", on: endpoint, key: NIOSSHPrivateKey(p256Key: key), permit: SendPermit())
    }
    #expect(await FileWatch.until(mac.folder, within: 10) { FileManager.default.fileExists(atPath: running.path) })
    attempt.cancel()
    await #expect(throws: CancellationError.self) { try await attempt.value }
    try await mac.anotherConnectionEnds()
    let closed = await watched.connectionsEnded(1)
    #expect(closed, "the app left the connection open")
  }

  @MainActor
  @Test(.timeLimit(.minutes(1)))
  func pairingWithAMacWhoseHostKeyIsNotTheInvitesSaysItsIdentityChanged() async throws {
    let mac = try KageE2E()
    let pairing = P256.Signing.PrivateKey()
    try mac.authorize(pairing.publicKey, command: "true")
    let invite = Self.invite(key: pairing, user: mac.user, port: mac.port)
    let store = Self.pairingStore(connection: .liveValue, clock: TestClock())

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.pairingFailed, timeout: .seconds(10))
    #expect(Self.saysTheIdentityChanged(store.state.step))
    #expect(mac.timesAccepted(pairing.publicKey) == 0)
  }

  @MainActor
  @Test(.timeLimit(.minutes(1)))
  func aChangedIdentityEndsTheWaitForTheCodeAtOnceAndSaysSo() async throws {
    let invite = Self.invite(key: .init(), user: "contract", port: 22)
    let checks = LockIsolated(0)
    let clock = TestClock()
    let store = Self.pairingStore(
      connection: MacConnectionClient(
        run: { _, _, _, _ in KageSSHOutput(exitStatus: 0, output: Data()) },
        authenticate: { _, _, _ in
          checks.withValue { $0 += 1 }
          throw KageSSHError.hostIdentityChanged
        }
      ),
      clock: clock
    )

    await store.send(.inviteScanned(invite.text))
    await store.receive(\.requestAnswered)
    await clock.advance(by: PairingFeature.confirmationPollInterval)
    await store.receive(\.pairingFailed)
    #expect(checks.value == 1)
    #expect(Self.saysTheIdentityChanged(store.state.step))
    await store.send(.startOverTapped)
  }

  private static let wellWithinTheLimit: Duration = .seconds(3)
  private static let limitWithSchedulingSlack: Duration = .milliseconds(5_500)
  static let otherHostKey = String(
    openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)

  private static func invite(key: P256.Signing.PrivateKey, user: String, port: Int)
    -> DevicePairingInvite
  {
    DevicePairingInvite(
      id: UUID(), key: key.rawRepresentation, macName: "Studio", user: user, port: port,
      addresses: ["127.0.0.1"],
      hostKeys: [otherHostKey], expiresAt: Date().addingTimeInterval(300))
  }

  @MainActor
  private static func pairingStore(
    connection: MacConnectionClient, clock: TestClock<Duration>
  ) -> TestStoreOf<PairingFeature> {
    let store = TestStore(
      initialState: withDependencies {
        $0.defaultFileStorage = .inMemory
      } operation: {
        PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
      }
    ) {
      PairingFeature()
    } withDependencies: {
      $0.deviceKeys = DeviceKeysClient(keys: { SoftwareDeviceKeys.make() })
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
      $0.macConnection = connection
      $0.continuousClock = clock
      $0.date = DateGenerator { Date() }
    }
    store.exhaustivity = .off
    return store
  }

  private static func saysTheIdentityChanged(_ step: PairingFeature.State.Step) -> Bool {
    guard case .failed(let message) = step else { return false }
    return message.contains("identity changed")
  }
}
