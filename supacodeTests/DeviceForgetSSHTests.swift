import Foundation
import Testing

@testable import supacode

/// The phone's Forget This Mac over this Mac's real SSH server.
@MainActor
@Suite(.serialized)
struct DeviceForgetSSHTests {
  private static let ssh = DeviceGateSSHServer.ssh
  private static let request = "kage1 forget-device"

  @Test(.timeLimit(.minutes(2)))
  func theTypingKeyHearsTheRemovalAndTheDevicesOtherConnectionsEnd() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    try await server.host.startSession()
    let watch = try DeviceGateStream(
      Self.ssh,
      server.arguments(.view, ["-T"]) + ["127.0.0.1", "kage1 watch \(DeviceGateHost.session)"],
      environment: server.host.processEnvironment(["TERM": "xterm-256color"]))
    #expect(await watch.waits(for: "ZMX_TASK_COMPLETED"))

    let start = ContinuousClock.now
    let removal = try await server.ssh(.typing, [], Self.request)
    #expect(removal.status == 0, "\(removal)")
    #expect(removal.output == DeviceSelfRemoval.answer + "\n")
    let ended = try #require(await watch.exit())
    #expect(ended.instant - start < .seconds(3))
    for access in DeviceAccess.allCases {
      let again = try await server.ssh(access, [], "kage1 snapshot")
      #expect(again.status == 255, "\(access): \(again)")
    }
    #expect(try DeviceRegistry(paths: server.host.paths).devices().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: server.host.paths.authorizedKeys.path(percentEncoded: false)))
    watch.stop()
    await server.host.stopSession()
  }

  @Test(.timeLimit(.minutes(2)))
  func aChannelOpenedAfterTheRemovalOnAConnectionMadeBeforeItIsRefused() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let shared = try await server.sharedConnection(.typing, "c-forget")
    defer { shared.stop() }
    let other = try await server.sharedConnection(.view, "c-forget-view")
    defer { other.stop() }
    let over = server.arguments(.typing, [], control: server.controlPath("c-forget")) + ["127.0.0.1"]
    let overOther = server.arguments(.view, [], control: server.controlPath("c-forget-view")) + ["127.0.0.1"]

    let removal = try await server.host.run(Self.ssh, over + [Self.request])
    #expect(removal.status == 0, "\(removal)")
    #expect(removal.output == DeviceSelfRemoval.answer + "\n")
    for (connection, arguments) in [(shared, over), (other, overOther)] {
      let start = ContinuousClock.now
      let late = try await server.host.run(Self.ssh, arguments + ["kage1 snapshot"])
      #expect(late.status != 0, "\(late)")
      #expect(!late.output.contains(DeviceGateHost.session))
      let ended = try #require(await connection.exit())
      #expect(ended.instant - start < .seconds(2))
    }
  }
}
