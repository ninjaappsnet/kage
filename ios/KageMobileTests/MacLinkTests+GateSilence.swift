import CryptoKit
import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Testing

@testable import KageMobileKit

/// What the Mac's gates count on when they leave once nothing arrives from the app any more.
extension MacLinkTests {
  @Test
  func theAppBeatsAtLeastTenTimesInTheSilenceAfterWhichTheMacsGatesLeave() {
    let beat = Duration.nanoseconds(LinkHeartbeat.interval.nanoseconds)
    #expect(beat * 10 <= DeviceSilenceLimits.standard.silence)
    #expect(beat < DeviceSilenceLimits.standard.look, "a look of the Mac may fall between two beats")
  }

  @Test(.timeLimit(.minutes(1)))
  func aConnectionWhoseThreadStoodStillIsGivenUpAndWhatWasTypedGoesOutAtMostOnce() async throws {
    let mac = try KageE2E()
    let key = P256.Signing.PrivateKey()
    let typed = mac.folder.appending(path: "typed-\(UUID().uuidString)")
    try mac.authorize(key.publicKey, command: "printf '\\001'; exec tee -a \(typed.path) >/dev/null")
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let link = try await MacLink.open(
      endpoint, key: NIOSSHPrivateKey(p256Key: key), heartbeat: .milliseconds(500), threads: threads)
    let typing = try await link.type("supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33")
    #expect(typing.write(Data("1".utf8)))
    #expect(await Self.holds(typed) { $0 == "1" })

    let standstill = HeldSignature()
    threads.next().execute { standstill.hold() }
    await standstill.hasBegun()
    #expect(typing.write(Data("2".utf8)))
    standstill.release(after: 5)
    #expect(await typing.end() == .failed)
    await link.closed()
    #expect(!typing.write(Data("3".utf8)))

    let again = try await MacLink.open(endpoint, key: NIOSSHPrivateKey(p256Key: key))
    let session = try await again.type("supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33")
    #expect(session.write(Data("4".utf8)))
    #expect(await Self.holds(typed) { $0.hasSuffix("4") })
    #expect(["14", "124"].contains(try String(contentsOf: typed, encoding: .utf8)))
    await again.close()
    try await threads.shutdownGracefully()
  }

  private static func holds(_ file: URL, _ isWanted: @escaping @Sendable (String) -> Bool) async -> Bool {
    await FileWatch.until(file.deletingLastPathComponent(), within: 10) {
      (try? String(contentsOf: file, encoding: .utf8)).map(isWanted) ?? false
    }
  }
}
