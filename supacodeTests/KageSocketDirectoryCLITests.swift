import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct KageSocketDirectoryCLITests {
  @Test(.timeLimit(.minutes(2)))
  func socketListsTheKageInTheFolder() async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let kage = try FakeKage(at: folder.socketOfThisProcess)
    defer { kage.shutdown() }
    let run = try await KageCLI.run(["socket"], socketDirectory: folder.sockets, home: folder.home)
    #expect(run.status == 0, "\(run.error)")
    #expect(run.output == kage.socket + "\n")
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      (["host", "snapshot"], "host-snapshot"),
      (["host", "notifications", "read", "-w", "worktree"], "host-notifications"),
      (["host", "pr", "merge", "-w", "worktree"], "host-pull-request"),
    ])
  func hostCommandsReachTheKageInTheFolder(_ arguments: [String], _ resource: String) async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let kage = try FakeKage(at: folder.socketOfThisProcess)
    defer { kage.shutdown() }
    let run = try await KageCLI.run(arguments, socketDirectory: folder.sockets, home: folder.home)
    #expect(run.status == 0, "\(run.error)")
    #expect(kage.received.value == [resource])
  }

  @Test(.timeLimit(.minutes(2)))
  func theGateReadsTheSnapshotOfTheKageInTheFolder() async throws {
    let host = try DeviceGateHost(socketName: "pid-\(getpid())")
    defer { host.shutdown() }
    let device = try host.addDevice()
    var gate = host.environment
    gate["SUPACODE_SOCKET_PATH"] = nil
    gate["SSH_ORIGINAL_COMMAND"] = "kage1 snapshot"
    let run = try await KageCLI.run(
      ["host", "gate", "--device", device.id.uuidString, "--access", "view"],
      socketDirectory: host.root.path(percentEncoded: false), home: host.paths.home.path(percentEncoded: false), gate)
    #expect(run.status == 0, "\(run.error)")
    #expect(run.output.contains("\"machineName\":\"test\""), "\(run.output)")
  }
}
