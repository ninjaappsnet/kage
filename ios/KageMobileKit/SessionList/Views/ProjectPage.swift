import ComposableArchitecture
import SwiftUI

/// All worktrees of a project, with all their tabs and everything that can be done there.
struct ProjectPage: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  let place: ProjectPlace

  var body: some View {
    let content = ProjectPageContent(store.state, place)
    ScrollViewReader { list in
      List(selection: $store.openTab.sending(\.tabOpened)) {
        if let status = content?.status { Section { ConnectionStatusLine(status: status) } }
        ForEach(content?.worktrees ?? []) { worktree in
          WorktreeSection(worktree: worktree, page: place, openTab: store.openTab)
        }
      }
      .task(id: [store.unread.worktree, store.sessionList.shownWorktree]) {
        guard let goal = goal(in: content) else { return }
        list.scrollTo(goal, anchor: .center)
        // The list only guesses the heights of rows it has never drawn, so the first scroll ends beside its goal.
        await Task.yield()
        list.scrollTo(goal, anchor: .center)
      }
    }
    .listPage()
    .navigationTitle(content?.name ?? "")
    .navigationSubtitle(content?.mac ?? "")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// The row the page opens at.
  private func goal(in content: ProjectPageContent?) -> AnyHashable? {
    if store.sessionList.isChosen(place) { return content?.worktrees.first?.actionsID }
    return (store.sessionList.shownWorktree ?? store.unread.worktree).map(AnyHashable.init)
  }
}

extension WorktreeContent {
  /// The row with New Conversation. Without tabs and a pull request it is the worktree's first.
  fileprivate var actionsID: AnyHashable {
    tabs.isEmpty ? AnyHashable(place) : AnyHashable("actions of \(id)")
  }
}

private struct WorktreeSection: View {
  let worktree: WorktreeContent
  let page: ProjectPlace
  let openTab: ProjectsFeature.OpenTab?
  @Environment(\.tabCommands) private var commands

  private var isMarked: Bool { commands?.isMarked(worktree.place) == true }

  var body: some View {
    Section {
      Group {
        ForEach(worktree.tabs) { tab in
          PageTabRow(tab: tab, page: page, isOpen: openTab == tab.id)
            .tag(tab.id)
            .tabRowActions(tab)
            .id(tab.id == worktree.tabs.first?.id ? AnyHashable(worktree.place) : AnyHashable(tab.id))
            .listRowBackground(mark(isFirst: tab.id == worktree.tabs.first?.id))
        }
        if let pullRequest = worktree.pullRequest {
          PullRequestRow(worktree: worktree, pullRequest: pullRequest)
            .listRowBackground(mark(isFirst: worktree.tabs.isEmpty))
        }
        WorktreeActions(worktree: worktree)
          .id(worktree.actionsID)
          .listRowBackground(mark(isFirst: worktree.tabs.isEmpty && worktree.pullRequest == nil, isLast: true))
      }
    } header: {
      WorktreeHeading(worktree: worktree, isMarked: isMarked)
    }
  }

  private func mark(isFirst: Bool, isLast: Bool = false) -> WorktreeMark? {
    isMarked ? WorktreeMark(isFirst: isFirst, isLast: isLast) : nil
  }
}

private struct WorktreeHeading: View {
  let worktree: WorktreeContent
  let isMarked: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(worktree.name)
        .foregroundStyle(Color.primary)
        .accessibilityAddTraits(isMarked ? [.isHeader, .isSelected] : .isHeader)
      if let branch = worktree.branch {
        Text(branch)
          .font(.caption.monospaced())
          .foregroundStyle(Color.secondary)
      }
    }
    .textCase(nil)
    .padding(isMarked ? 6 : 0)
    .background(isMarked ? WorktreeMark.headingColor : .clear, in: .rect(cornerRadius: 8))
  }
}

private struct PageTabRow: View {
  let tab: TabContent
  let page: ProjectPlace
  let isOpen: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    MarkedRow(
      mark: tab.mark, word: tab.mark?.word, isOpen: isOpen, row: SubagentsRow(tab: tab.id, page: page),
      subagents: tab.subagents
    ) {
      VStack(alignment: .leading, spacing: 2) {
        Text(tab.title)
          .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
        if tab.agents != nil || tab.subagents != nil {
          SessionPlace(worktree: nil, others: [tab.agents].compactMap(\.self), subagents: tab.subagents)
        }
      }
    }
  }
}

private struct WorktreeActions: View {
  let worktree: WorktreeContent
  @Environment(\.tabCommands) private var commands

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        conversation
        files
        NewTabMenu(worktree: worktree)
      }
      VStack(alignment: .leading, spacing: 8) {
        conversation
        HStack(spacing: 8) {
          files
          NewTabMenu(worktree: worktree)
        }
      }
      VStack(alignment: .leading, spacing: 12) {
        conversation
        files
        NewTabMenu(worktree: worktree)
      }
    }
    .buttonStyle(.bordered)
    .font(.subheadline)
  }

  private var conversation: some View {
    Button("New Conversation") { commands?.newConversation(worktree.place) }
      .accessibilityLabel("New Conversation in \(worktree.name)")
      .help("Write to a new Claude in \(worktree.name)")
  }

  @ViewBuilder private var files: some View {
    if let files = worktree.files {
      Button("Files") { commands?.showFiles(files) }
        .accessibilityLabel("Files of \(worktree.name)")
        .help("Browse the files of \(worktree.name)")
    }
  }
}
