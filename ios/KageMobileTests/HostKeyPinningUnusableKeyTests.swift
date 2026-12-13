import ConcurrencyExtras
import CryptoKit
import Foundation
import NIOPosix
import NIOSSH
import Testing

@testable import KageMobileKit

extension HostKeyPinningTests {
  @Test
  func theKeyThatCannotSignIsAnEnclaveKeyWhoseSignatureThrows() throws {
    let blob = try EnclaveKey.unableToSign().wrappedBlob
    let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob)
    #expect(throws: (any Error).self) { try key.signature(for: Data("login".utf8)) }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [1, 2])
  func aKeyThatCannotSignEndsTheDialAsUnusableAndIsTriedAtNoOtherAddress(addresses: Int) async throws {
    let mac = try KageE2E()
    let key = try EnclaveKey.unableToSign()
    try mac.authorize(key.publicKey, command: "true")
    let endpoint = MacEndpoint(
      addresses: Array(repeating: "127.0.0.1", count: addresses), port: mac.port, user: mac.user,
      hostKeys: [try mac.hostKey])
    let signatures = LockIsolated(0)
    let logBefore = mac.sshdLog.count

    await #expect(throws: KageSSHError.keyUnusable) {
      try await KageSSH.connect(
        to: endpoint, key: key.signingKey, limits: KageSSH.Limits(),
        willSign: { signatures.withValue { $0 += 1 } }
      ).close()
    }
    #expect(signatures.value == 1)
    let ended = await mac.waitForSSHDLog(within: 5) { log in
      KageE2E.connectionsEnded(in: log.dropFirst(logBefore)) == addresses
    }
    #expect(ended, "the app left a connection open")
    #expect(!mac.sshdLog.dropFirst(logBefore).contains("authenticating user"), "the Mac was sent the user name")
    #expect(mac.timesAccepted(key.publicKey) == 0)
  }

  @Test(.timeLimit(.minutes(1)), arguments: Ending.allCases)
  func aSignatureThatFailsAfterTheCallerWasToldItIsOverChangesNothing(ending: Ending) async throws {
    let mac = try KageE2E()
    let key = try EnclaveKey.unableToSign()
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    var limits = KageSSH.Limits()
    if ending == .loginLimit { limits.login = .seconds(1) }
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    let signature = HeldSignature()
    let logBefore = mac.sshdLog.count

    let attempt = Task { [limits] in
      try await KageSSH.connect(
        to: endpoint, key: key.signingKey, limits: limits, threads: threads, willSign: signature.hold
      ).close()
    }
    await signature.hasBegun()
    switch ending {
    case .loginLimit:
      await #expect(throws: KageSSHError.timedOut) { try await attempt.value }
    case .cancelled:
      attempt.cancel()
      await #expect(throws: CancellationError.self) { try await attempt.value }
    }
    signature.release()
    let ended = await mac.waitForSSHDLog(within: 5) { log in
      KageE2E.connectionsEnded(in: log.dropFirst(logBefore)) == 1
    }
    #expect(ended, "the app left the connection open")
    try await threads.shutdownGracefully()
  }

  @Test(.timeLimit(.minutes(1)))
  func aConnectionThatBreaksDuringTheLoginDoesNotBlameTheKey() async throws {
    let mac = try await FakeMac(breakingLogins: true)
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: mac.port, user: "contract", hostKeys: [mac.hostKey])
    await #expect(throws: KageSSHError.closed) {
      try await KageSSH.authenticate(on: endpoint, key: NIOSSHPrivateKey(p256Key: .init()))
    }
    #expect(mac.logins == ["contract"])
    try await mac.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func aKeyThatCannotSignIsNotBlamedForAnotherMachineOrForNoMachine() async throws {
    let mac = try KageE2E()
    let key = try EnclaveKey.unableToSign().signingKey
    let stranger = MacEndpoint(
      addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [Self.otherHostKey])
    await #expect(throws: KageSSHError.hostIdentityChanged) { try await KageSSH.authenticate(on: stranger, key: key) }
    let nobody = MacEndpoint(addresses: ["127.0.0.1"], port: 1, user: mac.user, hostKeys: [try mac.hostKey])
    await #expect(throws: KageSSHError.unreachable) { try await KageSSH.authenticate(on: nobody, key: key) }
  }
}
