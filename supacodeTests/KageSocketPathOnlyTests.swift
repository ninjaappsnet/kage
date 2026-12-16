import Foundation
import Testing

@testable import supacode

nonisolated struct KageSocketPathOnlyTests {
  private static let given = "/tmp/supacode-test/pid-10"
  private static let running = "/tmp/supacode-test/pid-20"

  private struct Steps {
    var alive: Set<String> = [KageSocketPathOnlyTests.running]
    var discoveries = 0
    var launches = 0

    mutating func choose(_ environment: [String: String]) throws -> String {
      try KageSocketChoice.socket(
        environment: environment.merging(["KAGE_SOCKET_PATH_ONLY": "1"]) { _, pathOnly in pathOnly },
        isAlive: { [alive] in alive.contains($0) },
        discover: {
          discoveries += 1
          return [KageSocketPathOnlyTests.running]
        },
        launch: {
          launches += 1
          return KageSocketPathOnlyTests.running
        }
      )
    }
  }

  @Test(arguments: [["SUPACODE_SOCKET_PATH": given], ["SUPACODE_SOCKET_PATH": ""], [:]])
  func withoutALiveGivenSocketKageIsNotRunningAndNoOtherIsLookedForOrLaunched(_ environment: [String: String])
    throws
  {
    var steps = Steps()
    #expect(throws: KageSocketChoice.Failure.notRunning) { try steps.choose(environment) }
    #expect(steps.discoveries == 0)
    #expect(steps.launches == 0)
  }

  @Test func notRunningSaysSoAndExitsUnavailable() {
    #expect(KageSocketChoice.Failure.notRunning.localizedDescription == "Kage isn't running.")
    #expect(KageSocketChoice.Failure.notRunning.exitStatus == 69)
  }

  @MainActor
  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      ["host", "snapshot"],
      ["host", "notifications", "read", "-w", "worktree"],
      ["host", "pr", "merge", "-w", "worktree"],
      ["host", "repo", "add", "/tmp/kage-socket-test"],
    ])
  func aCommandThatNeverLaunchesKageDoesNotListTheSocketFolder(_ arguments: [String]) async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let unreadable = FileManager.default
    try unreadable.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.sockets)
    defer { try? unreadable.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.sockets) }
    let gone = try ShortLivedProcess()
    await gone.end()
    let dead = folder.root.appending(path: "gone/pid-\(gone.pid)").path(percentEncoded: false)
    let run = try await KageCLI.run(
      arguments, socketDirectory: folder.sockets, home: folder.home,
      ["KAGE_SOCKET_PATH_ONLY": "1", "SUPACODE_SOCKET_PATH": dead])
    #expect(run.status == 69, "\(run.error)")
    #expect(run.error == "Error: Kage isn't running.\n", "\(run.error)")
  }

  @Test func aLiveGivenSocketIsUsed() throws {
    var steps = Steps(alive: [Self.given, Self.running])
    #expect(try steps.choose(["SUPACODE_SOCKET_PATH": Self.given]) == Self.given)
    #expect(steps.discoveries == 0)
    #expect(steps.launches == 0)
  }
}
