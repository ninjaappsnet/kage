import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Runs `DevCleanupScript` on a target. Test value: finds nothing, deletes
/// nothing, so the app-hosted test run never scans or deletes the real disk.
nonisolated struct DevCleanupClient: Sendable {
  var scan: @Sendable (DevCleanupTarget) async throws -> [DevCleanupScript.Candidate]
  var delete: @Sendable (DevCleanupTarget, [String]) async throws -> DevCleanupScript.DeleteResult
  /// The linked worktrees of `root` on this Mac whose branch counts as merged.
  var mergedWorktrees: @Sendable (_ root: String, _ mergedPullRequests: [String]) async throws -> Set<String>
}

/// Why a machine couldn't be scanned or cleaned.
nonisolated struct DevCleanupError: LocalizedError, Equatable {
  var message: String
  var errorDescription: String? { message }
}

nonisolated enum DevCleanupRunner {
  struct Invocation: Equatable, Sendable {
    var executableURL: URL
    var arguments: [String]
  }

  static func invocation(for target: DevCleanupTarget, mode: String) -> Result<Invocation, DevCleanupError> {
    let script = DevCleanupScript.arguments(mode: mode)
    switch target {
    case .thisMac:
      return .success(Invocation(executableURL: URL(filePath: script[0]), arguments: Array(script.dropFirst())))
    case .host(let host, _):
      guard RemoteKageCommand.isSafe(host) else {
        return .failure(DevCleanupError(message: "\(host.name)’s address or username isn’t valid."))
      }
      let ssh = SSHCommand.invocation(
        host: host.remoteHost,
        executable: script[0],
        arguments: Array(script.dropFirst()),
        workingDirectory: nil,
        extraOptions: SSHCommand.backgroundProbeOptions + ["-T"]
      )
      return .success(Invocation(executableURL: ssh.executableURL, arguments: ssh.arguments))
    }
  }

  /// The script's stdout, or why it couldn't run. ssh's own failure is 255.
  static func output(
    of result: RemotePasteProcess.Result,
    target: DevCleanupTarget
  ) -> Result<String, DevCleanupError> {
    if case .host(let host, _) = target, result.status == 255 {
      return .failure(DevCleanupError(message: "Couldn’t reach \(host.name)."))
    }
    guard result.status == 0 else {
      let lines = (String(bytes: result.stderr, encoding: .utf8) ?? "").split(whereSeparator: \.isNewline)
      return .failure(
        DevCleanupError(message: lines.last.map(String.init) ?? "The scan failed (exit \(result.status))."))
    }
    return .success(String(bytes: result.stdout, encoding: .utf8) ?? "")
  }

  static func run(_ target: DevCleanupTarget, mode: String, deletePaths: [String] = []) async throws -> String {
    let invocation = try invocation(for: target, mode: mode).get()
    let input = DevCleanupScript.input(
      repositoryRoots: target.repositoryRoots,
      mergedWorktreePaths: target.mergedWorktrees,
      deletePaths: deletePaths
    )
    let result: RemotePasteProcess.Result
    do {
      result = try await RemotePasteProcess.run(
        executableURL: invocation.executableURL, arguments: invocation.arguments, input: Data(input.utf8))
    } catch {
      throw DevCleanupError(message: error.localizedDescription)
    }
    return try output(of: result, target: target).get()
  }
}

nonisolated extension DevCleanupClient: DependencyKey {
  static let liveValue = DevCleanupClient(
    scan: { target in
      DevCleanupScript.candidates(fromScanOutput: try await DevCleanupRunner.run(target, mode: "scan"))
    },
    delete: { target, paths in
      DevCleanupScript.deleteResult(
        fromOutput: try await DevCleanupRunner.run(target, mode: "delete", deletePaths: paths))
    },
    mergedWorktrees: { root, merged in
      let target = DevCleanupTarget.thisMac(repositoryRoots: [root], mergedWorktrees: merged)
      return DevCleanupScript.mergedWorktrees(fromOutput: try await DevCleanupRunner.run(target, mode: "merged"))
    }
  )

  static let testValue = DevCleanupClient(
    scan: { _ in [] },
    delete: { _, _ in .init() },
    mergedWorktrees: { _, _ in [] }
  )
}

nonisolated extension DependencyValues {
  var devCleanupClient: DevCleanupClient {
    get { self[DevCleanupClient.self] }
    set { self[DevCleanupClient.self] = newValue }
  }
}
