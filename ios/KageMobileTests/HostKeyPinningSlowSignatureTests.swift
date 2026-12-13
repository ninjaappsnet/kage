import CryptoKit
import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Testing

@testable import KageMobileKit

extension HostKeyPinningTests {
  enum Ending: CaseIterable {
    case loginLimit
    case cancelled
  }

  @Test(.timeLimit(.minutes(1)), arguments: Ending.allCases, [true, false])
  func aSignatureMadeAfterTheCallerWasToldItIsOverSendsNoUserNameAndNoKey(ending: Ending, macKnowsTheKey: Bool)
    async throws
  {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    if macKnowsTheKey { try mac.authorize(key.publicKey, command: "true") }
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    var limits = KageSSH.Limits()
    if ending == .loginLimit { limits.login = .seconds(1) }
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    let signature = HeldSignature()
    let logBefore = mac.sshdLog.count

    let attempt = Task { [limits] in
      try await KageSSH.connect(
        to: endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: limits, threads: threads, willSign: signature.hold
      ).close()
    }
    await signature.hasBegun()
    signature.release(after: Self.signatureOutlastingTheTest)
    switch ending {
    case .loginLimit:
      await #expect(throws: KageSSHError.timedOut) { try await attempt.value }
    case .cancelled:
      attempt.cancel()
      await #expect(throws: CancellationError.self) { try await attempt.value }
    }
    #expect(mac.timesAccepted(key.publicKey) == 0)
    signature.release()

    let ended = await mac.waitForSSHDLog(within: 5) { log in
      let since = log.dropFirst(logBefore)
      return KageE2E.connectionsEnded(in: since) == 1 || since.contains("Accepted publickey")
    }
    #expect(ended, "the app left the connection open")
    #expect(mac.timesAccepted(key.publicKey) == 0, "the Mac accepted a login after the caller was told it's over")
    #expect(!mac.sshdLog.dropFirst(logBefore).contains("authenticating user"), "the Mac was sent the user name")
    try await threads.shutdownGracefully()
  }

  @Test(.timeLimit(.minutes(1)), arguments: [1, 2, NIOSingletons.groupLoopCountSuggestion])
  func aBlockedSignatureDoesNotHoldUpTheLoginLimit(threadsAndAddresses count: Int) async throws {
    let mac = try KageE2E()
    let silent = try LoopbackHost(port: mac.port)
    let endpoint = MacEndpoint(
      addresses: Array(repeating: LoopbackHost.address, count: count - 1) + ["127.0.0.1"], port: mac.port,
      user: mac.user, hostKeys: [try mac.hostKey])
    var limits = KageSSH.Limits()
    limits.login = .seconds(1)
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: count)
    let signature = HeldSignature()

    let attempt = Task { [limits] in
      try await KageSSH.connect(
        to: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), limits: limits, threads: threads,
        willSign: signature.hold
      ).close()
    }
    await signature.hasBegun()
    signature.release(after: Self.signatureOutlastingTheLimit)
    let clock = ContinuousClock()
    let asked = clock.now
    await #expect(throws: KageSSHError.timedOut) { try await attempt.value }
    #expect(clock.now - asked < Self.aboutASecond)
    signature.release()
    try await threads.shutdownGracefully()
    await silent.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func aBlockedSignatureDoesNotHoldUpTheLoginLimitOnTheThreadsTheAppUses() async throws {
    let mac = try KageE2E()
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    var limits = KageSSH.Limits()
    limits.login = .seconds(1)
    let signature = HeldSignature()
    let attempt = Task { [limits] in
      try await KageSSH.connect(
        to: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), limits: limits, willSign: signature.hold
      ).close()
    }
    await signature.hasBegun()
    signature.release(after: Self.signatureOutlastingTheLimit)
    let clock = ContinuousClock()
    let asked = clock.now
    await #expect(throws: KageSSHError.timedOut) { try await attempt.value }
    #expect(clock.now - asked < Self.aboutASecond)
    signature.release()
  }

  @Test(.timeLimit(.minutes(1)))
  func aSignatureBlockingTheThreadDoesNotHoldUpTheLimitForFindingTheMac() async throws {
    let silent = try LoopbackHost()
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: silent.port, user: "contract", hostKeys: [Self.otherHostKey])
    var limits = KageSSH.Limits()
    limits.find = .seconds(1)
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let signature = HeldSignature()
    threads.next().execute { signature.hold() }
    await signature.hasBegun()
    signature.release(after: Self.signatureOutlastingTheLimit)

    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.timedOut) {
      _ = try await KageSSH.connect(
        to: endpoint, key: NIOSSHPrivateKey(p256Key: .init()), limits: limits, threads: threads)
    }
    #expect(clock.now - started < Self.aboutASecond)
    signature.release()
    try await threads.shutdownGracefully()
    await silent.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func aSignatureBlockingTheThreadDoesNotHoldUpTheLimitOfACommand() async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    try mac.authorize(key.publicKey, command: "echo done")
    let endpoint = MacEndpoint(addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    #expect(KageSSH.Limits().command == .seconds(30))
    var limits = KageSSH.Limits()
    limits.command = .seconds(1)
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let connection = try await KageSSH.connect(
      to: endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: limits, threads: threads)
    let signature = HeldSignature()
    threads.next().execute { signature.hold() }
    await signature.hasBegun()
    signature.release(after: Self.signatureOutlastingTheLimit)

    let clock = ContinuousClock()
    let started = clock.now
    await #expect(throws: KageSSHError.noAnswer) { try await connection.run("kage1 snapshot") }
    #expect(clock.now - started < Self.aboutASecond)
    signature.release()
    connection.close()
    try await threads.shutdownGracefully()
  }

  private static let aboutASecond: Duration = .seconds(2)
  private static let signatureOutlastingTheLimit: Double = 5
  private static let signatureOutlastingTheTest: Double = 20
}
