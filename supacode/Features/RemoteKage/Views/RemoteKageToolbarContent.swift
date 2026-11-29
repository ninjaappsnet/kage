import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The window toolbar while a remote Kage worktree is selected, laid out like
/// a local worktree's (`WorktreeToolbarContent`): the file explorer toggle,
/// then the same title view showing the worktree over its project, with the
/// host as the remote mark. Editor, script and pull request controls stay
/// local-only, since they act on this Mac's checkout.
struct RemoteKageToolbarContent: ToolbarContent {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection
  let scheme: ColorScheme
  let isFileExplorerVisible: Bool
  let onToggleFileExplorer: () -> Void
  @Shared(.settingsFile) private var settingsFile

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      Button(action: onToggleFileExplorer) {
        Image(systemName: "folder")
          .symbolVariant(isFileExplorerVisible ? .fill : .none)
      }
      .accessibilityLabel(isFileExplorerVisible ? "Hide File Explorer" : "Show File Explorer")
      .help(
        AppShortcut.helpText(
          "Toggle File Explorer",
          shortcut: AppShortcuts.toggleFileExplorer.effective(from: settingsFile.global.shortcutOverrides)
        )
      )
    }

    if let title {
      ToolbarItem(placement: .navigation) {
        TerminalSchemeHost(scheme: scheme) {
          WorktreeToolbarTitleView(content: title)
            .appChromeTextSize(settingsFile.global.chromeTextSize)
            // One element with the remote wording; the shared view would
            // call the host a worktree.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
        }
      }
      .sharedBackgroundVisibility(.hidden)
    }
  }

  private var accessibilityLabel: String {
    guard let host = store.hosts.first(where: { $0.id == selection.hostID }) else { return "" }
    return RemoteKageWorktreeDetail.toolbarAccessibilityLabel(
      hostName: host.name,
      snapshot: store.hostStates[host.id]?.lastSnapshot,
      worktreeID: selection.worktreeID
    )
  }

  private var title: WorktreeToolbarTitleContent? {
    guard let host = store.hosts.first(where: { $0.id == selection.hostID }) else { return nil }
    return RemoteKageWorktreeDetail.toolbarTitle(
      hostName: host.name,
      snapshot: store.hostStates[host.id]?.lastSnapshot,
      worktreeID: selection.worktreeID
    )
  }
}
