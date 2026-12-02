import Dependencies
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Asks a real host's Kage, through real ssh and its CLI, to add a folder that
/// isn't there, so nothing on the host changes. Off unless
/// `KAGE_ADD_REPO_E2E_HOST` (`user@address`) is set, e.g.
/// `TEST_RUNNER_KAGE_ADD_REPO_E2E_HOST=me@mini.ts.net xcodebuild test …`. The
/// host must run a Kage that knows `kage host repo`.
nonisolated struct RemoteKageAddRepositoryLiveHostTests {
  private static let destination = ProcessInfo.processInfo.environment["KAGE_ADD_REPO_E2E_HOST"]

  @Test(.enabled(if: destination != nil), .timeLimit(.minutes(1)))
  func theHostJournalsTheRequestOnceAndSaysWhyItCantAddIt() async throws {
    let parts = try #require(Self.destination?.split(separator: "@", maxSplits: 1).map(String.init))
    try #require(parts.count == 2)
    let host = RemoteKageHost(name: "E2E", username: parts[0], address: parts[1])
    let missing = "/tmp/kage-e2e-missing-\(UUID().uuidString)"
    let request = HostRepositoryRequest(operationID: UUID(), createdAt: Date(), kind: .add, path: missing)

    let (first, again) = try await withDependencies {
      $0.shellClient = .live
    } operation: {
      let client = RemoteKageClient.liveValue
      let first = try await client.repositoryCommand(host, RemoteKageCommand.defaultCLIPath, request)
      let again = try await client.repositoryCommand(host, RemoteKageCommand.defaultCLIPath, request)
      return (first, again)
    }

    #expect(first.operationID == request.operationID.uuidString)
    #expect(first.phase == "failed")
    #expect(first.message == "No folder at \(missing).")
    #expect(again == first)
  }
}
