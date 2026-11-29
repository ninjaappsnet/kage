import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Swaps the shared inspector's content for a remote worktree's while one is
/// selected: the window keeps one `.inspector` (bound to the same pane and
/// presented state the toolbar buttons toggle), so a remote selection shows the
/// host's pull request and notifications in the same column a local one uses.
/// Appended as one modifier on `WorktreeStatusInspectorContainer`; without a
/// remote selection it returns the local content untouched. The store is
/// passed in: the `remoteKageStore` environment only reaches the sidebar column.
struct RemoteKageInspectorSwap: ViewModifier {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection?
  let pane: WorktreeInspectorPane

  func body(content: Content) -> some View {
    if let selection {
      RemoteKageInspectorContent(store: store, selection: selection, pane: pane)
    } else {
      content
    }
  }
}

private struct RemoteKageInspectorContent: View {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection
  let pane: WorktreeInspectorPane
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let hostName = store.hosts.first(where: { $0.id == selection.hostID })?.name ?? "the host"
    Group {
      switch pane {
      case .git:
        RemoteKagePullRequestPane(store: store, selection: selection, hostName: hostName)
      case .notifications:
        RemoteKageNotificationsPane(store: store, selection: selection, hostName: hostName)
      case .files:
        ContentUnavailableView(
          "Files on \(hostName)",
          systemImage: "folder",
          description: Text("Use the file explorer beside the terminal (⌥⌘E) to browse this worktree.")
        )
      }
    }
    .appChromeBaseFont(settingsFile.global.chromeTextSize)
  }
}

// MARK: - Pull request

private struct RemoteKagePullRequestPane: View {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection
  let hostName: String
  @State private var pendingConfirmation: RepositoriesFeature.PullRequestAction?

  var body: some View {
    let pullRequest = store.state.pullRequest(for: selection)
    Group {
      if let pullRequest {
        WorktreeGitInspectorView(
          pullRequest: pullRequest,
          isFolder: false,
          isCheckingPullRequest: false,
          capabilities: RemoteKagePullRequestActions.capabilities(numberSigil: pullRequest.numberSigil),
          onPullRequestAction: { action in handle(action, pullRequest: pullRequest) }
        )
      } else if store.state.unreadNotificationCount(for: selection) == nil {
        ContentUnavailableView(
          "Update \(hostName)",
          systemImage: "arrow.down.circle",
          description: Text("\(hostName)'s Kage is too old to report pull requests. Update it from the sidebar.")
        )
      } else {
        ContentUnavailableView(
          "No Pull Request",
          systemImage: "arrow.triangle.pull",
          description: Text("\(hostName) shows no pull request for this worktree.")
        )
      }
    }
    .confirmationDialog(
      confirmationTitle,
      isPresented: Binding(get: { pendingConfirmation != nil }, set: { if !$0 { pendingConfirmation = nil } }),
      titleVisibility: .visible
    ) {
      if let action = pendingConfirmation {
        Button(confirmationButton(action), role: action == .close ? .destructive : nil) {
          store.send(.pullRequestAction(selection, action))
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(hostName) runs it with its own GitHub login. If it fails, \(hostName) shows why.")
    }
  }

  private var confirmationTitle: String {
    switch pendingConfirmation {
    case .merge: "Merge this pull request on \(hostName)?"
    case .close: "Close this pull request on \(hostName)?"
    default: ""
    }
  }

  private func confirmationButton(_ action: RepositoriesFeature.PullRequestAction) -> String {
    action == .close ? "Close Pull Request" : "Merge"
  }

  private func handle(_ action: RepositoriesFeature.PullRequestAction, pullRequest: ForgePullRequest) {
    switch RemoteKagePullRequestActions.route(action, pullRequest: pullRequest) {
    case .open(let url):
      NSWorkspace.shared.open(url)
    case .copy(let text):
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    case .confirmOnHost:
      pendingConfirmation = action
    case .runOnHost:
      store.send(.pullRequestAction(selection, action))
    case .unavailable:
      break
    }
  }
}

// MARK: - Notifications

private struct RemoteKageNotificationsPane: View {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection
  let hostName: String

  var body: some View {
    if let notifications = store.state.notifications(for: selection) {
      if notifications.isEmpty {
        ContentUnavailableView(
          "No Unread Notifications",
          systemImage: "bell.slash",
          description: Text("Unread agent and terminal notifications from \(hostName) appear here.")
        )
      } else {
        List {
          ForEach(notifications) { notification in
            RemoteKageNotificationRow(
              notification: notification,
              onSelect: {
                if let tabID = notification.tabID {
                  store.send(.selectTab(selection, tabID: tabID))
                }
                store.send(.notificationsRead(selection, notificationID: notification.id))
              },
              onMarkRead: { store.send(.notificationsRead(selection, notificationID: notification.id)) },
              onDismiss: { store.send(.notificationsDismissed(selection, notificationID: notification.id)) }
            )
          }
        }
        // Laid out like the local notifications pane (`NotificationsInspectorContent`).
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .safeAreaBar(edge: .top) {
          HStack {
            Text("Unread on \(hostName)")
              .appFont(.subheadline, weight: .medium)
            Spacer()
            Menu {
              Button {
                store.send(.notificationsRead(selection, notificationID: nil))
              } label: {
                Label("Mark All as Read", systemImage: "checkmark.circle")
              }
              Button(role: .destructive) {
                store.send(.notificationsDismissed(selection, notificationID: nil))
              } label: {
                Label("Dismiss All", systemImage: "trash")
              }
            } label: {
              Image(systemName: "ellipsis")
                .appFont(.headline)
                .contentShape(.rect)
                .accessibilityLabel("More notification actions")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Mark all of this worktree's notifications read, or dismiss them, on \(hostName)")
          }
          .padding(.horizontal)
          .padding(.vertical)
        }
      }
    } else {
      ContentUnavailableView(
        "Update \(hostName)",
        systemImage: "arrow.down.circle",
        description: Text("\(hostName)'s Kage is too old to report notifications. Update it from the sidebar.")
      )
    }
  }
}

/// A host notification, drawn like the local inspector's row: source mark,
/// title, relative time, the unread dot, three lines of body.
private struct RemoteKageNotificationRow: View {
  let notification: HostSnapshot.Notification
  let onSelect: () -> Void
  let onMarkRead: () -> Void
  let onDismiss: () -> Void
  @Environment(\.pixelLength) private var pixelLength

  var body: some View {
    let agent = SkillAgent(rawValue: notification.title.lowercased())
    let title = agent?.displayName ?? (notification.title.isEmpty ? "Terminal" : notification.title)
    Button(action: onSelect) {
      HStack(alignment: .top, spacing: 10) {
        Group {
          if let agent {
            AgentBadgeView(agent: agent, size: 22)
          } else {
            Image(systemName: "bell.fill")
              .appFont(.caption2)
              .foregroundStyle(.secondary)
              .frame(width: 22, height: 22)
              .background(.bar, in: .circle)
              .overlay(Circle().strokeBorder(.separator, lineWidth: pixelLength))
              .accessibilityHidden(true)
          }
        }
        .padding(.top, 1)
        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
              .appFont(.subheadline, weight: .semibold)
              .lineLimit(1)
            Spacer(minLength: 6)
            Text(Date(timeIntervalSince1970: notification.createdAt), style: .relative)
              .appFont(.caption)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
              .fixedSize()
            Circle()
              .fill(.orange)
              .frame(width: 6, height: 6)
              .accessibilityHidden(true)
          }
          if !notification.body.isEmpty {
            Text(Self.markdown(notification.body))
              .appFont(.callout)
              .lineLimit(3)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        Image(systemName: "chevron.forward")
          .appFont(.caption)
          .foregroundStyle(.tertiary)
          .padding(.top, 1)
          .accessibilityHidden(true)
      }
      .padding(.vertical, 4)
      .contentShape(.rect)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.plain)
    .help("Show the tab that posted this and mark it read on the host")
    .contextMenu {
      Button(action: onMarkRead) {
        Label("Mark as Read", systemImage: "checkmark.circle")
      }
      Button(role: .destructive, action: onDismiss) {
        Label("Dismiss", systemImage: "xmark")
      }
    }
  }

  private static func markdown(_ string: String) -> AttributedString {
    (try? AttributedString(markdown: string, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(string)
  }
}
