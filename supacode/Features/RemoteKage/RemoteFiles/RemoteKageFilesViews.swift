import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The explorer column of a remote worktree: the same docked `FileExplorerPanel`
/// as a local worktree, reading through the host's `RemoteFileSystemSource`,
/// or a message when the host's Kage can't serve files.
struct RemoteKageExplorerColumn: View {
  let hostName: String
  let source: RemoteFileSystemSource
  /// Copies dropped or pasted files onto the host.
  let importer: FileExplorerImporter
  let rootURL: URL
  let openFileURL: URL?
  let status: RemoteKageServeSession.Status?
  let preview: FilePreview
  let onClose: () -> Void

  var body: some View {
    switch RemoteKageFilesPresentation.resolve(status: status, hostName: hostName) {
    case .explorer(let isConnecting):
      FileExplorerPanel(
        rootURL: rootURL,
        source: source,
        openFileURL: openFileURL,
        preview: preview,
        importer: importer,
        onClose: onClose
      )
      .overlay {
        if isConnecting {
          ProgressView("Connecting to \(hostName)…")
            .controlSize(.small)
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 8))
        }
      }
    case .unavailable(let title, let message, let systemImage):
      RemoteKageExplorerUnavailable(title: title, message: message, systemImage: systemImage, onClose: onClose)
    }
  }
}

private struct RemoteKageExplorerUnavailable: View {
  let title: String
  let message: String
  let systemImage: String
  let onClose: () -> Void
  @Shared(.appStorage("fileExplorerWidth")) private var storedWidth = 260.0
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        HStack {
          Spacer(minLength: 0)
          Button(action: onClose) {
            Image(systemName: "xmark")
              .accessibilityLabel("Close File Explorer")
          }
          .buttonStyle(.borderless)
          .help(
            AppShortcut.helpText(
              "Close File Explorer",
              shortcut: AppShortcuts.toggleFileExplorer.effective(from: settingsFile.global.shortcutOverrides)
            )
          )
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        Divider()
        ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(width: CGFloat(storedWidth))
      .background(.bar)
      Divider()
    }
  }
}
