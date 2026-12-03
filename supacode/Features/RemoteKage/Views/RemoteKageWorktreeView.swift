import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The detail for a remote Kage worktree selected in the sidebar: a flat strip
/// of its tabs on the host, and for the shown tab either a live attached
/// terminal or a polled screen preview with quick answers.
struct RemoteKageWorktreeView: View {
  let store: StoreOf<RemoteKageFeature>
  let selection: RemoteKageSelection

  var body: some View {
    let state = store.state
    let host = state.host(selection.hostID)
    let hostState = state.hostStates[selection.hostID]
    let worktree = state.worktree(for: selection)
    if let unavailable = RemoteKageWorktreeDetail.unavailable(host: host, hostState: hostState, worktree: worktree) {
      if unavailable == .connecting {
        ProgressView(unavailable.message)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView(
          unavailable.title,
          systemImage: unavailable.systemImage,
          description: Text(unavailable.message)
        )
      }
    } else if let host, let worktree {
      RemoteKageWorktreeContent(
        store: store,
        host: host,
        selection: selection,
        worktree: worktree,
        snapshot: hostState?.lastSnapshot
      )
    }
  }
}

private struct RemoteKageWorktreeContent: View {
  let store: StoreOf<RemoteKageFeature>
  let host: RemoteKageHost
  let selection: RemoteKageSelection
  let worktree: HostSnapshot.Worktree
  let snapshot: HostSnapshot?
  /// Shared with local worktrees, so ⌥⌘E means the same thing everywhere.
  @Shared(.appStorage("fileExplorerVisible")) private var isFileExplorerVisible = false
  /// One viewer per remote worktree, so switching worktrees and back keeps an
  /// unsaved buffer instead of dropping it.
  @State private var viewers: [RemoteKageSelection: FileViewerModel] = [:]
  /// A file whose opening would replace unsaved edits, awaiting confirmation.
  @State private var pendingFileToOpen: URL?
  /// Debug driver only (`explorer-root:`).
  @State private var debugExplorerRoot: URL?
  /// A tab restart under another host account, awaiting confirmation.
  @State private var pendingRestart: RemoteKageRestartRequest?
  /// Whether this window is key and visible; a shown tab is read only then.
  @State private var windowActivity: WindowActivityState = .inactive
  /// A tab whose close awaits confirmation.
  @State private var pendingClose: HostSnapshot.Tab?
  @Shared(.settingsFile) private var settingsFile

  /// The host's accounts the menus offer; empty with one account or an older host.
  private var claudeAccounts: [HostSnapshot.ClaudeAccountInfo] {
    RemoteKageClaudeAccounts.menuAccounts(snapshot?.claudeAccounts)
  }

  var body: some View {
    let selectedTabID = RemoteKageWorktreeDetail.selectedTabID(
      in: worktree.tabs,
      stored: store.selectedTabByWorktree[selection]
    )
    let selectedTab = worktree.tabs.first { $0.id == selectedTabID }
    let mounted = RemoteKageWorktreeDetail.mountedTerminals(
      hostID: host.id,
      tabs: worktree.tabs,
      attachedTabs: store.attachedTabs,
      zmxPath: snapshot?.zmxPath
    )
    let viewer = viewers[selection]
    let needsFiles = RemoteKageFiles.needsConnection(
      isExplorerVisible: isFileExplorerVisible,
      isViewerOpen: viewer != nil
    )
    // Created (not opened) on demand; the session opens only while held below.
    let source = needsFiles ? RemoteKageFileSessions.shared.source(for: host, reportedCLIPath: snapshot?.cliPath) : nil
    HStack(spacing: 0) {
      if isFileExplorerVisible, let source {
        RemoteKageExplorerColumn(
          hostName: host.name,
          source: source,
          importer: .remote(host: host),
          rootURL: debugExplorerRoot
            ?? RemoteKageFiles.explorerRootURL(
              tabs: worktree.tabs,
              selectedTabID: selectedTabID,
              worktreePath: worktree.path
            ),
          openFileURL: viewer?.fileURL,
          status: RemoteKageFileSessions.shared.status(for: host.id),
          onOpenFile: { openFile($0, source: source) },
          onClose: toggleFileExplorer
        )
        .id(selection)
        .transition(.move(edge: .leading).combined(with: .opacity))
      }
      VStack(spacing: 0) {
        // The title and the file explorer toggle live in the window toolbar
        // (`RemoteKageToolbarContent`), like a local worktree's.
        RemoteKageTabStrip(
          hostID: host.id,
          hostName: host.name,
          tabs: worktree.tabs,
          selectedTabID: selectedTabID,
          attachedTabs: store.attachedTabs,
          claudeAccounts: claudeAccounts,
          restartingTabs: Set(store.pendingRestarts.keys),
          closingTabs: store.closingTabs,
          select: { tabID in store.send(.selectTab(selection, tabID: tabID)) },
          close: { tab in
            let key = RemoteKageTabKey(hostID: host.id, tabID: tab.id)
            if RemoteKageTabClose.needsConfirmation(settingsFile.global.confirmCloseTab) {
              pendingClose = tab
            } else {
              store.send(.tabSessions(.close(key)))
            }
          },
          restart: { tab, account in
            pendingRestart = RemoteKageRestartRequest(tabID: tab.id, tabTitle: tab.title, account: account)
          },
          newTab: { command in store.send(.newTab(selection, command: command)) },
          newClaudeTab: { accountID in store.send(.newTabWithClaudeAccount(selection, accountID: accountID)) }
        )
        Divider()
        HStack(spacing: 0) {
          VStack(spacing: 0) {
            ZStack {
              // Every attached tab stays mounted, hidden when not shown, so switching
              // tabs never drops its SSH session. Unmounting one detaches it.
              ForEach(mounted) { terminal in
                let isShown = terminal.key.tabID == selectedTabID
                RemoteKageAttachedTerminalView(
                  host: host,
                  zmxPath: terminal.zmxPath,
                  session: terminal.session,
                  onExit: { store.send(.detachTab(terminal.key)) }
                )
                .opacity(isShown ? 1 : 0)
                .allowsHitTesting(isShown)
                .accessibilityHidden(!isShown)
              }
              if let selectedTab {
                let key = RemoteKageTabKey(hostID: host.id, tabID: selectedTab.id)
                if !mounted.contains(where: { $0.key == key }) {
                  RemoteKageScreenPreview(
                    hostName: host.name,
                    preview: RemoteKageTabPreview.resolve(
                      tab: selectedTab,
                      screen: store.screens[key],
                      screenError: store.screenErrors[key],
                      start: store.tabStarts[key]
                    ),
                    retry: { retry in
                      switch retry {
                      case .start: store.send(.tabSessions(.start(key)))
                      case .refresh: store.send(.refreshScreen(key))
                      }
                    }
                  )
                }
              } else {
                ContentUnavailableView(
                  "No Tabs",
                  systemImage: "terminal",
                  description: Text("This worktree has no terminal tabs on \(host.name). Start one with New Tab.")
                )
              }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let selectedTab {
              let key = RemoteKageTabKey(hostID: host.id, tabID: selectedTab.id)
              Divider()
              RemoteKageTabActionBar(
                hostName: host.name,
                tab: selectedTab,
                isAttached: mounted.contains { $0.key == key },
                isStartingToAttach: store.tabStarts[key]?.attachWhenRunning == true,
                availability: RemoteKageAttachAvailability.resolve(zmxPath: snapshot?.zmxPath, tab: selectedTab),
                attachShortcut: AppShortcuts.attachRemoteTab.effective(from: settingsFile.global.shortcutOverrides),
                send: { store.send($0(key)) }
              )
            }
          }
          if let viewer {
            RemoteKageFileViewerPane(model: viewer, onClose: { viewers[selection] = nil })
              .transition(.move(edge: .trailing).combined(with: .opacity))
          }
        }
      }
    }
    .task(id: selection) {
      // Records the shown tab and loads its preview when the worktree opens.
      if let selectedTabID {
        store.send(.selectTab(selection, tabID: selectedTabID))
      }
    }
    .onChange(of: selectedTabID) { _, newValue in
      // The recorded tab closed on the host: record the fallback, loading its preview.
      guard let newValue, store.selectedTabByWorktree[selection] != newValue else { return }
      store.send(.selectTab(selection, tabID: newValue))
    }
    // Seen by viewing, as focusing a local surface is: the shown tab's unread
    // notifications are marked read on the host, now and as new ones land.
    .task(
      id: RemoteKageShownTab(
        tabID: selectedTabID, unreadIDs: shownTabUnreadIDs(selectedTabID), activity: windowActivity)
    ) {
      guard
        let tabID = RemoteKageWorktreeDetail.tabToMarkRead(
          tabID: selectedTabID,
          unreadIDs: shownTabUnreadIDs(selectedTabID),
          activity: windowActivity,
          isAppActive: NSApplication.shared.isActive
        )
      else { return }
      store.send(.remoteTabShown(selection, tabID: tabID))
    }
    .background(WindowFocusObserverView { windowActivity = $0 })
    // Holds the host's file channel while the explorer or the viewer is on
    // screen; leaving (or closing both) releases it, and it closes 30 s later.
    .task(id: RemoteKageFilesLease(hostID: host.id, isNeeded: needsFiles)) {
      guard let source else { return }
      await source.session.hold()
    }
    .confirmationDialog(
      "Discard unsaved changes to \(viewer?.displayName ?? "the open file")?",
      isPresented: Binding(
        get: { pendingFileToOpen != nil },
        set: { if !$0 { pendingFileToOpen = nil } }
      )
    ) {
      Button("Discard Changes", role: .destructive) {
        if let url = pendingFileToOpen, let viewer {
          Task { await viewer.open(url) }
        }
        pendingFileToOpen = nil
      }
      Button("Cancel", role: .cancel) { pendingFileToOpen = nil }
    } message: {
      Text("Opening another file replaces the edits in the viewer.")
    }
    .confirmationDialog(
      "Restart Tab as \(pendingRestart?.account.name ?? "")?",
      isPresented: Binding(
        get: { pendingRestart != nil },
        set: { if !$0 { pendingRestart = nil } }
      )
    ) {
      Button("Restart Tab", role: .destructive) {
        if let request = pendingRestart {
          store.send(
            .restartTab(RemoteKageTabKey(hostID: host.id, tabID: request.tabID), accountID: request.account.id))
        }
        pendingRestart = nil
      }
      Button("Cancel", role: .cancel) { pendingRestart = nil }
    } message: {
      Text(
        """
        Restarting ends this tab's session on \(host.name) and stops everything running in it. \
        Claude Code resumes the same conversation as \(pendingRestart?.account.name ?? "that account"), \
        started the way it was before.
        """
      )
    }
    .confirmationDialog(
      "Close \(pendingClose.map { $0.title.isEmpty ? "Tab" : $0.title } ?? "Tab")?",
      isPresented: Binding(
        get: { pendingClose != nil },
        set: { if !$0 { pendingClose = nil } }
      )
    ) {
      Button("Close Tab", role: .destructive) {
        if let tab = pendingClose {
          store.send(.tabSessions(.close(RemoteKageTabKey(hostID: host.id, tabID: tab.id))))
        }
        pendingClose = nil
      }
      Button("Cancel", role: .cancel) { pendingClose = nil }
    } message: {
      Text("Closing ends this tab's session on \(host.name) and stops everything running in it.")
    }
    .focusedSceneAction(
      \.remoteAttachToggleAction,
      enabled: attachToggle(selectedTab: selectedTab, mounted: mounted) != nil,
      token: selectedTab.map {
        RemoteKageAttachToggleToken(tabID: $0.id, kind: attachToggle(selectedTab: $0, mounted: mounted))
      }
    ) {
      guard let selectedTab, let kind = attachToggle(selectedTab: selectedTab, mounted: mounted) else { return }
      let key = RemoteKageTabKey(hostID: host.id, tabID: selectedTab.id)
      switch kind {
      case .attach: store.send(.attachTab(key))
      case .detach: store.send(.detachTab(key))
      }
    }
    #if DEBUG
      .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
        guard let command = RemoteKageFilesDebugCommands.shared.latest?.command else { return }
        runDebugCommand(command)
      }
    #endif
  }

  private func attachToggle(
    selectedTab: HostSnapshot.Tab?,
    mounted: [RemoteKageWorktreeDetail.MountedTerminal]
  ) -> RemoteKageAttachToggle.Kind? {
    guard let selectedTab else { return nil }
    let key = RemoteKageTabKey(hostID: host.id, tabID: selectedTab.id)
    return RemoteKageAttachToggle.action(
      isAttached: mounted.contains { $0.key == key },
      availability: RemoteKageAttachAvailability.resolve(zmxPath: snapshot?.zmxPath, tab: selectedTab)
    )
  }

  private func shownTabUnreadIDs(_ tabID: String?) -> [String] {
    guard let tabID else { return [] }
    return (store.state.notifications(for: selection) ?? []).filter { $0.tabID == tabID }.map(\.id)
  }

  private func toggleFileExplorer() {
    withAnimation(.easeOut(duration: 0.2)) {
      $isFileExplorerVisible.withLock { $0.toggle() }
    }
  }

  private func openFile(_ url: URL, source: RemoteFileSystemSource) {
    let viewer = viewers[selection]
    switch RemoteKageFileViewerOpening.decide(
      requested: url,
      shown: viewer?.fileURL,
      isDirty: viewer?.isDirty ?? false
    ) {
    case .alreadyShown:
      return
    case .confirmDiscard:
      pendingFileToOpen = url
    case .open:
      let model = viewer ?? FileViewerModel(source: source)
      if viewer == nil {
        withAnimation(.easeOut(duration: 0.2)) { viewers[selection] = model }
      }
      Task { await model.open(url) }
    }
  }

  #if DEBUG
    private func runDebugCommand(_ command: RemoteKageFilesDebugCommand) {
      let viewer = viewers[selection]
      switch command.verb {
      case "explorer":
        $isFileExplorerVisible.withLock { $0 = command.argument != "off" }
      case "explorer-root":
        debugExplorerRoot =
          command.argument.isEmpty ? nil : URL(filePath: command.argument, directoryHint: .isDirectory)
      case "open":
        openFile(
          URL(filePath: command.argument),
          source: RemoteKageFileSessions.shared.source(for: host, reportedCLIPath: snapshot?.cliPath)
        )
      case "append":
        viewer?.text += command.argument
      case "save":
        if let viewer { Task { await viewer.save() } }
      case "reload":
        if let viewer { Task { await viewer.reloadFromDisk() } }
      case "close":
        viewers[selection] = nil
      case "import":
        // `import:<local path>|<remote directory>`: the explorer's copy, without a drag.
        let parts = command.argument.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let host = host
        Task {
          do {
            let landed = try await FileExplorerImporter.remote(host: host).importItems(
              [URL(filePath: parts[0])], URL(filePath: parts[1], directoryHint: .isDirectory))
            RemoteFileImport.debugLogger.info("Debug import landed: \(landed)")
          } catch {
            RemoteFileImport.debugLogger.error("Debug import failed: \(error.localizedDescription)")
          }
        }
      default:
        break
      }
    }
  #endif
}

/// Identity of the file channel hold: re-evaluated when the host changes or
/// when the files UI appears / goes away.
private struct RemoteKageFilesLease: Hashable {
  let hostID: RemoteKageHost.ID
  let isNeeded: Bool
}

/// Identity of the published ⇧⌘A action: the shown tab and what the chord does to it.
private struct RemoteKageAttachToggleToken: Hashable {
  let tabID: String
  let kind: RemoteKageAttachToggle.Kind?
}

/// A restart asked for from a tab's context menu, awaiting confirmation.
private struct RemoteKageRestartRequest: Equatable {
  let tabID: String
  let tabTitle: String
  let account: HostSnapshot.ClaudeAccountInfo
}

private struct RemoteKageTabStrip: View {
  let hostID: RemoteKageHost.ID
  let hostName: String
  let tabs: [HostSnapshot.Tab]
  let selectedTabID: String?
  let attachedTabs: Set<RemoteKageTabKey>
  let claudeAccounts: [HostSnapshot.ClaudeAccountInfo]
  let restartingTabs: Set<RemoteKageTabKey>
  let closingTabs: Set<RemoteKageTabKey>
  let select: (String) -> Void
  let close: (HostSnapshot.Tab) -> Void
  let restart: (HostSnapshot.Tab, HostSnapshot.ClaudeAccountInfo) -> Void
  let newTab: (_ command: String?) -> Void
  let newClaudeTab: (_ accountID: String) -> Void

  var body: some View {
    HStack(spacing: 4) {
      tabList
      RemoteKageNewTabControls(
        hostName: hostName,
        claudeAccounts: claudeAccounts,
        newTab: newTab,
        newClaudeTab: newClaudeTab
      )
      .padding(.trailing, 10)
      .padding(.bottom, 6)
    }
  }

  private var tabList: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 4) {
        ForEach(tabs) { tab in
          let key = RemoteKageTabKey(hostID: hostID, tabID: tab.id)
          RemoteKageTabButton(
            tab: tab,
            isSelected: tab.id == selectedTabID,
            isAttached: attachedTabs.contains(key),
            accountTag: RemoteKageClaudeAccounts.tagName(of: tab, accounts: claudeAccounts),
            isRestarting: restartingTabs.contains(key),
            isClosing: closingTabs.contains(key),
            select: { select(tab.id) },
            close: { close(tab) }
          )
          .contextMenu {
            Button("Close Tab", systemImage: "xmark") {
              close(tab)
            }
            .disabled(closingTabs.contains(key))
            .help("Close this tab on \(hostName), ending its session")
            if !claudeAccounts.isEmpty {
              let current = RemoteKageClaudeAccounts.currentAccountID(of: tab, accounts: claudeAccounts)
              Menu("Restart Tab with Claude Account") {
                ForEach(claudeAccounts, id: \.id) { account in
                  Button {
                    restart(tab, account)
                  } label: {
                    if account.id == current {
                      Label(account.menuTitle, systemImage: "checkmark")
                    } else {
                      Text(account.menuTitle)
                    }
                  }
                  .disabled(account.id == current || restartingTabs.contains(key))
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 6)
    }
    .scrollIndicators(.never)
  }
}

private struct RemoteKageTabButton: View {
  let tab: HostSnapshot.Tab
  let isSelected: Bool
  let isAttached: Bool
  let accountTag: String?
  let isRestarting: Bool
  let isClosing: Bool
  let select: () -> Void
  let close: () -> Void
  @State private var isHovering = false

  var body: some View {
    let title = tab.title.isEmpty ? "Tab" : tab.title
    Button(action: select) {
      HStack(spacing: 4) {
        if isAttached {
          Image(systemName: "link")
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Attached")
        }
        Text(title)
          .appFont(.callout, weight: tab.isAwaitingInput ? .semibold : nil)
          .lineLimit(1)
        if let accountTag {
          Text(accountTag)
            .appFont(.caption2)
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.quaternary, in: .capsule)
            .fixedSize()
            .help("Claude Code in this tab runs as \(accountTag)")
            .accessibilityLabel("Claude account \(accountTag)")
        }
        AgentAvatarGroupView(instances: RemoteKageSidebarModel.agentInstances(for: [tab]).known, size: 12)
        if isRestarting {
          ProgressView()
            .controlSize(.mini)
            .accessibilityLabel("Restarting")
        }
        if tab.isAwaitingInput {
          RemoteKageAwaitingInputMark()
        }
        if isClosing {
          ProgressView()
            .controlSize(.mini)
            .accessibilityLabel("Closing")
        } else {
          Button(action: close) {
            Image(systemName: "xmark")
              .imageScale(.small)
              .contentShape(.rect)
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
          .opacity(isHovering || isSelected ? 1 : 0)
          .accessibilityLabel("Close \(title)")
          .help("Close \(title), ending its session on the host")
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background {
        if isSelected {
          RoundedRectangle(cornerRadius: 6).fill(.quaternary)
        }
      }
      .overlay {
        if tab.isAwaitingInput {
          RoundedRectangle(cornerRadius: 6).strokeBorder(.orange)
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .help(isAttached ? "Show \(title) (attached)" : "Show \(title)")
  }
}

private struct RemoteKageScreenPreview: View {
  let hostName: String
  let preview: RemoteKageTabPreview
  let retry: (RemoteKageTabPreview.Retry) -> Void

  var body: some View {
    switch preview {
    case .screen(let screen):
      screenText(screen)
    case .loading:
      ProgressView("Loading screen…")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .starting:
      ProgressView("Starting on \(hostName)…")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .failed(let reason, let kind):
      ContentUnavailableView {
        Label(
          kind == .start ? "Couldn't Start This Tab" : "Couldn't Load This Tab", systemImage: "exclamationmark.triangle"
        )
      } description: {
        Text(reason)
      } actions: {
        Button("Retry") { retry(kind) }
          .help(
            kind == .start
              ? "Ask \(hostName) to start this tab's session again" : "Load this tab's screen from \(hostName) again")
      }
    }
  }

  private func screenText(_ screen: String) -> some View {
    ScrollView([.vertical, .horizontal]) {
      Text(screen)
        .appFont(.body, monospaced: true)
        .textSelection(.enabled)
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
    .defaultScrollAnchor(.bottomLeading)
  }
}

private struct RemoteKageTabActionBar: View {
  let hostName: String
  let tab: HostSnapshot.Tab
  let isAttached: Bool
  let isStartingToAttach: Bool
  let availability: RemoteKageAttachAvailability
  let attachShortcut: AppShortcut?
  /// Sends the action built from the shown tab's key.
  let send: ((RemoteKageTabKey) -> RemoteKageFeature.Action) -> Void

  var body: some View {
    HStack(spacing: 8) {
      if isAttached {
        Spacer(minLength: 0)
        Button("Detach", systemImage: "eject") {
          send { .detachTab($0) }
        }
        .help(RemoteKageAttachToggle.help(isAttached: true, hostName: hostName, shortcut: attachShortcut))
      } else {
        if tab.isAwaitingInput {
          Label("Waiting for input", systemImage: "exclamationmark.bubble.fill")
            .foregroundStyle(.orange)
            .appFont(.callout)
          ForEach(RemoteKageQuickAnswer.allCases) { answer in
            Button(answer.title) {
              send { .quickAnswer($0, text: answer.text) }
            }
            .help(answer.help)
          }
        }
        Spacer(minLength: 0)
        Button("Refresh", systemImage: "arrow.clockwise") {
          send { .refreshScreen($0) }
        }
        .help("Reload this tab's screen from \(hostName)")
        attachButton
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
  }

  @ViewBuilder
  private var attachButton: some View {
    switch availability {
    case .available:
      if isStartingToAttach {
        ProgressView()
          .controlSize(.small)
          .accessibilityLabel("Starting the session to attach")
      }
      Button("Attach", systemImage: "terminal") {
        send { .attachTab($0) }
      }
      .disabled(isStartingToAttach)
      .help(RemoteKageAttachToggle.help(isAttached: false, hostName: hostName, shortcut: attachShortcut))
    case .unavailable(let reason):
      Button("Attach", systemImage: "terminal") {}
        .disabled(true)
        .help(reason)
    }
  }
}

/// The new-tab controls at the right end of a remote worktree's tab strip,
/// where a local worktree's strip has them: `+` opens a shell tab, the
/// chevron menu a Claude tab (as any of the host's accounts).
private struct RemoteKageNewTabControls: View {
  let hostName: String
  let claudeAccounts: [HostSnapshot.ClaudeAccountInfo]
  let newTab: (_ command: String?) -> Void
  let newClaudeTab: (_ accountID: String) -> Void

  var body: some View {
    HStack(spacing: 2) {
      Button {
        newTab(nil)
      } label: {
        Image(systemName: "plus")
          .frame(width: 22, height: 22)
          .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("New Tab")
      .help("New Tab: open a shell in this worktree on \(hostName)")
      Menu {
        Button("New Claude Tab", systemImage: "sparkles") {
          newTab("claude")
        }
        .help("Open a tab running claude in this worktree on \(hostName)")
        if !claudeAccounts.isEmpty {
          Section("New Claude Tab as") {
            ForEach(claudeAccounts, id: \.id) { account in
              Button(account.menuTitle) {
                newClaudeTab(account.id)
              }
              .help("Open a tab on \(hostName) running claude as \(account.name)")
            }
          }
        }
      } label: {
        Image(systemName: "chevron.down")
          .imageScale(.small)
          .frame(width: 16, height: 22)
          .contentShape(.rect)
          .accessibilityHidden(true)
      }
      .menuStyle(.button)
      .buttonStyle(.borderless)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("More New Tab Options")
      .help("More ways to open a tab on \(hostName), such as a Claude tab")
    }
    .foregroundStyle(.secondary)
  }
}

/// The `.task` identity for "this tab is on screen with these unread
/// notifications": a change of either re-runs the seen-by-viewing read.
private struct RemoteKageShownTab: Equatable {
  let tabID: String?
  let unreadIDs: [String]
  let activity: WindowActivityState
}
