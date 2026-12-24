import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Thin main-actor gathering for the `host-snapshot` socket query: reads the
/// live app state and hands plain values to `HostSnapshotBuilder`. Kept free of
/// logic so the builder carries the tests.
enum HostSnapshotRuntime {
  private static let logger = SupaLogger("HostSnapshot")

  @MainActor
  static func inputs(state: AppFeature.State, runtime: ContentRuntime = .liveValue) -> HostSnapshotBuilder.Inputs {
    @Dependency(\.zmxClient) var zmxClient
    let repositories = state.repositories
    let tabs = Dictionary(
      uniqueKeysWithValues: state.terminals.layouts.map { layoutState in
        (layoutState.id, tabInputs(layout: layoutState.layout, runtime: runtime))
      }
    )
    let agents = state.agentPresence.records.map { key, record in
      HostSnapshotBuilder.AgentInput(
        surfaceID: key.surfaceID,
        kind: key.agent.rawValue,
        activity: record.activity.rawValue,
        processID: HostSnapshotBuilder.claudeProcess(key.agent, pids: record.pids)
      )
    }
    let notifications = Dictionary(
      uniqueKeysWithValues: repositories.sidebarItems.map { item in
        (
          item.id,
          HostSnapshotBuilder.NotificationsInput(
            unreadCount: item.unseenSurfaces.reduce(0) { $0 + $1.count },
            notifications: Array(item.notifications)
          )
        )
      }
    )
    let pullRequests = Dictionary(
      uniqueKeysWithValues: repositories.sidebarItems.compactMap { item in
        item.pullRequest.map { (item.id, $0) }
      }
    )
    let resources = Bundle.main.resourceURL
    return HostSnapshotBuilder.Inputs(
      repositories: Array(repositories.repositories),
      sidebar: repositories.sidebar,
      tabsByWorktree: tabs,
      agents: agents,
      zmxPath: zmxClient.executableURL()?.path(percentEncoded: false),
      cliPath: resources?.appending(path: "bin/supacode", directoryHint: .notDirectory).path(percentEncoded: false),
      kageVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
      machineName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
      claudeAccounts: HostSnapshotBuilder.claudeAccounts(
        file: state.claudeAccounts.file, usages: state.claudeAccounts.usages),
      notificationsByWorktree: notifications,
      pullRequestsByWorktree: pullRequests,
      repositoryOperations: HostSnapshotBuilder.repositoryOperations(
        journal: state.hostRepositoryOperations.journal, progress: state.hostRepositoryOperations.progress),
      homePath: HostRepositoryRegistration.standardized(
        FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)),
      claudeAccountsFile: state.claudeAccounts.file
    )
  }

  @MainActor
  static func tabInputs(
    layout: PaneLayout,
    runtime: ContentRuntime,
    isSessionRunning: (UUID) -> Bool = { HostTabSessions.isRunning(surfaceID: $0) }
  ) -> [HostSnapshotBuilder.TabInput] {
    let focusedTabID = layout.focusedPaneID.flatMap { layout.panes[id: $0]?.selectedTabID }
    return layout.panes.flatMap { pane in
      pane.tabs.map { tab in
        HostSnapshotBuilder.TabInput(
          id: tab.id.rawValue,
          title: TabTitle.resolved(for: tab, runtime: runtime),
          isFocused: tab.id == focusedTabID,
          surfaceID: tab.content.id.rawValue,
          isTerminal: tab.content.kind == .terminal,
          usesZmx: !tab.content.state.isEphemeral,
          workingDirectory: (runtime.content(for: tab.content.id) as? TerminalContent)?.reportedWorkingDirectory,
          claudeAccountID: ClaudeSurfaceAccounts.byContentID[tab.content.id.rawValue],
          isSessionRunning: !tab.content.state.isEphemeral && isSessionRunning(tab.content.id.rawValue)
        )
      }
    }
  }

  /// Answers the `host-snapshot` query: one row holding the snapshot JSON.
  @MainActor
  static func respond(params: [String: String], clientFD: Int32, store: StoreOf<AppFeature>) {
    do {
      let state = store.withState { $0 }
      var inputs = inputs(state: state)
      if DeviceSubagents.isAsked(for: params) {
        inputs.subagentsBySurface = state.agentPresence.subagentsBySurface.mapValues(DeviceSubagents.init)
      }
      let snapshot = HostSnapshotBuilder.build(inputs)
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: try HostSnapshotBuilder.queryRows(snapshot))
    } catch {
      logger.warning("host-snapshot failed: \(error)")
      AgentHookSocketServer.sendCommandResponse(
        clientFD: clientFD, ok: false, error: "Could not build the host snapshot.")
    }
  }
}
