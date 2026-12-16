import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// The one decision whether a terminal may start in a worktree on this Mac.
/// Ghostty opens an unrelated folder when the one asked for is gone, so only a
/// terminal whose session still runs may come back there.
@MainActor
struct WorktreeTerminalGate {
  var folders: WorktreeFolderClient
  var reportGone: (Worktree.ID) -> Void

  private static let logger = SupaLogger("WorktreeTerminalGate")

  static func reporting(to terminalManager: WorktreeTerminalManager) -> Self {
    @Dependency(WorktreeFolderClient.self) var folders
    return Self(folders: folders) { [weak terminalManager] worktreeID in
      Task { @MainActor in
        terminalManager?.appStore?.send(.worktreeRefresh(.folderGone(worktreeID)))
      }
    }
  }

  func admits(_ contentID: ContentID, origin: ContentOrigin, in worktree: Worktree) -> Bool {
    guard let folder = worktree.localWorkingDirectory, !folders.exists(folder) else { return true }
    reportGone(worktree.id)
    if origin == .restored, folders.isSessionRunning(contentID) { return true }
    Self.logger.info("Refusing a terminal in \(worktree.id.rawValue): its folder is gone")
    return false
  }
}
