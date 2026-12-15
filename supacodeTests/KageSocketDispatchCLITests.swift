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
    try #require(FileManager.default.createFile(atPath: folder.sockets + "/pid-1", contents: nil))
    let run = try await KageCLI.run(
      ["worktree", "focus", "-w", "worktree"], socketDirectory: folder.sockets, home: folder.home)
    #expect(run.status == 1, "\(run.error)")
    #expect(run.error.contains("Multiple Kage instances found."), "\(run.error)")
    #expect(run.error.contains(folder.sockets + "/pid-1"), "\(run.error)")
    #expect(kage.received.value.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: KageCLI.launchMarker(home: folder.home)))
  }
}
