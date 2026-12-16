import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct KageSocketDispatchCLITests {
  @Test(.timeLimit(.minutes(2)))
  func aDeeplinkCommandWithNoKageRunningLaunchesKage() async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let run = try await KageCLI.run(
      ["worktree", "focus", "-w", "worktree"], socketDirectory: folder.sockets, home: folder.home)
    let launched = FileManager.default.contents(atPath: KageCLI.launchMarker(home: folder.home))
    #expect(launched == Data("open -a Kage\n".utf8), "\(run.error)")
    #expect(run.error.contains("Timed out waiting for Kage to start."), "\(run.error)")
  }

  @Test(.timeLimit(.minutes(2)))
  func twoRunningKagesAreTheMultipleInstancesErrorAndReceiveNothing() async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let kage = try FakeKage(at: folder.socketOfThisProcess)
    defer { kage.shutdown() }
    let owner = try ShortLivedProcess()
    let other = try FakeKage(at: folder.sockets + "/pid-\(owner.pid)")
    defer { other.shutdown() }
    let run = try await KageCLI.run(
      ["worktree", "focus", "-w", "worktree"], socketDirectory: folder.sockets, home: folder.home)
    await owner.end()
    #expect(run.status == 1, "\(run.error)")
    #expect(run.error.contains("Multiple Kage instances found."), "\(run.error)")
    #expect(run.error.contains(kage.socket) && run.error.contains(other.socket), "\(run.error)")
    #expect(kage.received.value.isEmpty)
    #expect(other.received.value.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: KageCLI.launchMarker(home: folder.home)))
  }
}
