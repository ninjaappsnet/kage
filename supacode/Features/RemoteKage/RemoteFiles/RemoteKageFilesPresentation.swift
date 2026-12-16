import Foundation

/// What the remote file explorer column shows for the host's channel status.
nonisolated enum RemoteKageFilesPresentation: Equatable, Sendable {
  /// The docked explorer, with a "Connecting…" overlay until the first answer.
  /// An offline link still shows it: the tree keeps its last listing and the
  /// panel's own banner says why it stopped updating.
  case explorer(isConnecting: Bool)
  /// Nothing to browse until Kage is updated on one side.
  case unavailable(title: String, message: String, systemImage: String)

  static func resolve(status: RemoteKageServeSession.Status?, hostName: String) -> Self {
    switch status {
    case nil, .idle, .connecting:
      return .explorer(isConnecting: true)
    case .connected, .unavailable(.offline):
      return .explorer(isConnecting: false)
    case .unavailable(.needsUpdate):
      return .unavailable(
        title: "Update Kage on \(hostName)",
        message:
          "Browsing files on \(hostName) needs a newer Kage there. Update Kage on that Mac, then reopen the explorer.",
        systemImage: "arrow.down.circle"
      )
    case .unavailable(.hostIsNewer):
      return .unavailable(
        title: "Update Kage on This Mac",
        message: "\(hostName) runs a newer Kage whose file protocol this Mac doesn't understand yet.",
        systemImage: "arrow.down.circle"
      )
    }
  }
}

/// Pure decisions behind the remote worktree's files UI.
enum RemoteKageFiles {
  /// The explorer's root: the selected tab's folder, else the worktree.
  static func explorerRootURL(tabs: [HostSnapshot.Tab], selectedTabID: String?, worktreePath: String) -> URL {
    URL(
      filePath: RemoteKageWorktreeDetail.explorerRoot(
        tabs: tabs,
        selectedTabID: selectedTabID,
        worktreePath: worktreePath
      ),
      directoryHint: .isDirectory
    )
  }

  /// The host's file channel stays open only while the explorer or a file is on
  /// screen.
  static func needsConnection(isExplorerVisible: Bool, isFileShown: Bool) -> Bool {
    isExplorerVisible || isFileShown
  }
}
