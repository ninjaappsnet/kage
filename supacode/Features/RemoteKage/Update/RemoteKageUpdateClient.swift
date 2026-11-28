import ComposableArchitecture
import Foundation

/// Runs `RemoteKageUpdate` on a host. Test value: never touches a host.
nonisolated struct RemoteKageUpdateClient: Sendable {
  /// Updates the host's Kage to `version`; returns the version installed.
  var update: @Sendable (_ host: RemoteKageHost, _ version: String) async throws -> String
}

nonisolated extension RemoteKageUpdateClient: DependencyKey {
  static let liveValue = RemoteKageUpdateClient(
    update: { host, version in
      let invocation = try RemoteKageUpdate.invocation(host: host, version: version).get()
      // No timeout here: the script bounds every step itself (downloads 8 min,
      // quit and relaunch 30 s each) and ssh's keepalives end a dead link.
      let result: RemotePasteProcess.Result
      do {
        result = try await RemotePasteProcess.run(
          executableURL: invocation.executableURL, arguments: invocation.arguments, input: Data())
      } catch {
        throw RemoteKageUpdateError(message: error.localizedDescription)
      }
      return try RemoteKageUpdate.outcome(
        fromOutput: String(bytes: result.stdout, encoding: .utf8) ?? "", status: result.status
      ).get()
    }
  )

  static let testValue = RemoteKageUpdateClient(
    update: { _, _ in throw RemoteKageUpdateError(message: "No updates in tests.") }
  )
}

nonisolated extension DependencyValues {
  var remoteKageUpdateClient: RemoteKageUpdateClient {
    get { self[RemoteKageUpdateClient.self] }
    set { self[RemoteKageUpdateClient.self] = newValue }
  }
}
