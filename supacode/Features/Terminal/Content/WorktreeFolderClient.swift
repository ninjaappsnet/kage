import ComposableArchitecture
import Foundation

/// Looks at this Mac right now: a worktree's listed state is only as fresh as
/// the last refresh.
nonisolated struct WorktreeFolderClient: Sendable {
  var exists: @Sendable (URL) -> Bool
  var isSessionRunning: @Sendable (ContentID) -> Bool
}

nonisolated extension WorktreeFolderClient: DependencyKey {
  static let liveValue = live(environment: ProcessInfo.processInfo.environment)

  static func live(environment: [String: String]) -> WorktreeFolderClient {
    WorktreeFolderClient(
      exists: { folder in
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(
          atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
      },
      isSessionRunning: {
        ZmxSessionSocket.answers(at: HostTabSessions.socketPath(surfaceID: $0.rawValue, env: environment))
      }
    )
  }

  static let testValue = WorktreeFolderClient(exists: { _ in true }, isSessionRunning: { _ in false })
}
