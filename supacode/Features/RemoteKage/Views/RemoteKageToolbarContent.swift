import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The window toolbar while a remote Kage worktree is selected, laid out like
/// a local worktree's (`WorktreeToolbarContent`): the file explorer toggle,
/// then the same title view showing the worktree over its project, with the
/// host as the remote mark. Editor, script and pull request controls stay
/// local-only, since they act on this Mac's checkout. The pull request and bell
/// buttons toggle the same inspector panes as locally;
/// `RemoteKageInspectorSwap` fills them with the host's data.
struct RemoteKageToolbarContent: ToolbarContent {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection
  let scheme: ColorScheme
  let isFileExplorerVisible: Bool
  let onToggleFileExplorer: () -> Void
  let terminalManager: WorktreeTerminalManager
  let inspectorPane: WorktreeInspectorPane
  let inspectorPresented: Bool
  let onActivateInspector: (WorktreeInspectorPane) -> Void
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

    ToolbarSpacer(.flexible)

    // Only a host new enough to report them (nil count = older host).
    if let unreadCount = store.state.unreadNotificationCount(for: selection) {
      ToolbarItemGroup {
        let chromeForeground = terminalManager.chromeOverlayTint()
        let chromeTint = chromeForeground.opacity(0.2)
        WorktreeGitStatusButton(
          pullRequest: store.state.pullRequest(for: selection),
          isSelected: inspectorPresented && inspectorPane == .git,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.git) }
        )
        WorktreeNotificationsToolbarButton(
          unreadCount: unreadCount,
          isSelected: inspectorPresented && inspectorPane == .notifications,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.notifications) }
        )
        .modifier(RemoteKageInspectorDebugTrigger(onActivateInspector: onActivateInspector))
      }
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

/// Debug sandbox driver: `scripts/dev-sandbox-app.sh remote inspector:git|notifications`
/// toggles a remote inspector pane, so it can be snapshotted without
/// Accessibility permission (Debug builds with `KAGE_DEBUG_SNAPSHOT_DIR` only).
private struct RemoteKageInspectorDebugTrigger: ViewModifier {
  let onActivateInspector: (WorktreeInspectorPane) -> Void

  func body(content: Content) -> some View {
    #if DEBUG
      content
        .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
          guard let command = RemoteKageFilesDebugCommands.shared.latest?.command, command.verb == "inspector"
          else { return }
          switch command.argument {
          case "git": onActivateInspector(.git)
          case "notifications": onActivateInspector(.notifications)
          default: break
          }
        }
    #else
      content
    #endif
  }
}
