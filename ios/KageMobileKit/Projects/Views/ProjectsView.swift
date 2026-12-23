import ComposableArchitecture
import SwiftUI

struct ProjectsView: View {
  @Bindable var store: StoreOf<ProjectsFeature>

  var body: some View {
    let content = ProjectsContent(store.shownMacs, forgetting: store.push.forgetting)
    List(selection: $store.openTab.sending(\.tabOpened)) {
      UnreadEntry(store: store)
      ForEach(content.macs) { mac in
        MacSection(
          mac: mac,
          onTryAgain: { store.send(.macs(.element(id: mac.id, action: .tryAgainTapped))) },
          onForget: { store.send(.forgetTapped(mac.id)) },
          onNotifications: { store.send(.push(.settingsShown(mac.id))) },
          onFiles: { store.send(.filesTapped($0)) }
        )
      }
    }
    .navigationTitle(content.title)
    .toolbar {
      Button("Add Mac", systemImage: "plus") { store.send(.addMacTapped) }
        .help("Pair with another Mac")
    }
    .sheet(item: $store.scope(state: \.files, action: \.files)) { files in
      FilesView(store: files).alert($store.scope(state: \.alertOverNews, action: \.alert))
    }
    .tabCommands(store)
    .modifier(WorktreeNews(store: store))
    .pushSettings(store)
  }
}

private struct MacSection: View {
  let mac: MacContent
  let onTryAgain: () -> Void
  let onForget: () -> Void
  let onNotifications: () -> Void
  let onFiles: (FilesFeature.Worktree) -> Void

  var body: some View {
    Section {
      if let status = mac.status {
        ConnectionStatusRow(status: status, onTryAgain: onTryAgain, onForget: onForget)
      }
      if !mac.reportsNews { OlderMacNotice() }
      switch mac.list {
      case .none:
        EmptyView()
      case .empty(let message):
        Text(message)
          .foregroundStyle(.secondary)
      case .projects(let projects):
        ForEach(projects) { ProjectRows(project: $0, onFiles: onFiles) }
      }
    } header: {
      MacHeader(mac: mac, onForget: onForget, onNotifications: onNotifications)
    }
  }
}

private struct MacHeader: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  let mac: MacContent
  let onForget: () -> Void
  let onNotifications: () -> Void

  var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      VStack(alignment: .leading) {
        HStack {
          Image(systemName: "desktopcomputer")
            .accessibilityHidden(true)
          Spacer()
          options
        }
        Text(mac.name)
      }
    } else {
      HStack {
        Label(mac.name, systemImage: "desktopcomputer")
        Spacer()
        options
      }
    }
  }

  private var options: some View {
    Menu("Options for \(mac.name)", systemImage: "ellipsis.circle") {
      Button("Notifications…", systemImage: "bell", action: onNotifications)
      Button("Forget This Mac", systemImage: "trash", role: .destructive, action: onForget)
        .disabled(mac.isForgetting)
    }
    .labelStyle(.iconOnly)
    .help("Notifications from \(mac.name), or forget it")
  }
}

private struct ConnectionStatusRow: View {
  let status: ConnectionStatus
  let onTryAgain: () -> Void
  let onForget: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        if status.isWorking { ProgressView() }
        Text(status.text)
          .font(.callout)
          .foregroundStyle(status.isStopped ? .primary : .secondary)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(status.text)
      if status.isStopped {
        HStack {
          Button("Try Again", action: onTryAgain)
            .help("Connect to this Mac again")
          Button("Forget This Mac", role: .destructive, action: onForget)
            .help("Remove this Mac from this device")
        }
        .buttonStyle(.bordered)
      }
    }
  }
}

private struct ProjectRows: View {
  let project: ProjectContent
  let onFiles: (FilesFeature.Worktree) -> Void

  var body: some View {
    Text(project.name)
      .font(.headline)
    ForEach(project.worktrees) { worktree in
      WorktreeRow(worktree: worktree)
        .filesButton(worktree.files, onFiles: onFiles)
        .newTabMenu(worktree)
        .hangingIconLabelsAtAccessibilitySizes()
        .worktreeNews(worktree)
      ForEach(worktree.tabs) { tab in
        TabRow(tab: tab)
          .tag(tab.id)
          .tabRowActions(tab)
      }
    }
  }
}

private struct WorktreeRow: View {
  let worktree: WorktreeContent

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(worktree.name)
        if let branch = worktree.branch {
          Text(branch)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
        }
      }
    } icon: {
      Image(systemName: "arrow.triangle.branch")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
    .font(.subheadline)
  }
}

private struct TabRow: View {
  let tab: TabContent

  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(tab.title)
          .lineLimit(1)
        if let agents = tab.agents {
          Text(agents)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      Spacer()
      if tab.isAwaitingInput {
        Image(systemName: "exclamationmark.bubble.fill")
          .foregroundStyle(.orange)
          .accessibilityLabel("Waiting for you")
      }
    }
    .padding(.leading)
  }
}
