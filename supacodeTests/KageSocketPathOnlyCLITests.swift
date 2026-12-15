import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct KageSocketPathOnlyCLITests {
  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      ["host", "snapshot"],
      ["host", "notifications", "read", "-w", "worktree"],
      ["host", "pr", "merge", "-w", "worktree"],
      ["worktree", "list"],
      ["worktree", "focus", "-w", "worktree"],
    ])
  func withoutItsOwnKageACommandFailsAndTheKageInTheFolderReceivesNothing(_ arguments: [String]) async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let other = try FakeKage(at: folder.socketOfThisProcess)
    defer { other.shutdown() }
    let gone = try ShortLivedProcess()
    await gone.end()
    let dead = folder.root.appending(path: "gone/pid-\(gone.pid)").path(percentEncoded: false)
    #expect(kill(gone.pid, 0) == -1)
    for given in [dead, ""] {
      let run = try await KageCLI.run(
        arguments, socketDirectory: folder.sockets, home: folder.home,
        ["KAGE_SOCKET_PATH_ONLY": "1", "SUPACODE_SOCKET_PATH": given])
      #expect(run.status == 69, "\(given): \(run.error)")
      #expect(run.error.contains("Kage isn't running."), "\(given): \(run.error)")
    }
    #expect(other.received.value.isEmpty)
  }
}
