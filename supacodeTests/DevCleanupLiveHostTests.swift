import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Runs the scan through the real ssh invocation (the script as one `sh -c`
/// argument through `SSHCommand`'s quoting and the host's login shell). Scan
/// mode only: it never deletes. Off unless `KAGE_DEV_CLEANUP_E2E_HOST`
/// (`user@address`) is set; `KAGE_DEV_CLEANUP_E2E_ROOTS` (colon-separated) adds
/// repository roots on the host, e.g.
/// `TEST_RUNNER_KAGE_DEV_CLEANUP_E2E_HOST=me@mini.ts.net xcodebuild test …`.
nonisolated struct DevCleanupLiveHostTests {
  private static let destination = ProcessInfo.processInfo.environment["KAGE_DEV_CLEANUP_E2E_HOST"]
  private static let roots = (ProcessInfo.processInfo.environment["KAGE_DEV_CLEANUP_E2E_ROOTS"] ?? "")
    .split(separator: ":").map(String.init)

  @Test(.enabled(if: destination != nil), .timeLimit(.minutes(5)))
  func scansAHostOverTheRealSSHInvocation() async throws {
    let parts = try #require(Self.destination?.split(separator: "@", maxSplits: 1).map(String.init))
    try #require(parts.count == 2)
    let host = RemoteKageHost(name: "E2E", username: parts[0], address: parts[1])

    let output = try await DevCleanupRunner.run(.host(host, repositoryRoots: Self.roots), mode: "scan")
    let candidates = DevCleanupScript.candidates(fromScanOutput: output)

    #expect(candidates.allSatisfy { $0.path.hasPrefix("/") })
    if !Self.roots.isEmpty {
      #expect(!candidates.isEmpty)
    }
  }
}
