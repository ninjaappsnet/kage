import ComposableArchitecture
import SwiftUI

/// Shows the unread list and the pull requests over the projects, and scrolls to the worktree of a notification.
struct WorktreeNews: ViewModifier {
  @Bindable var store: StoreOf<ProjectsFeature>

  func body(content: Content) -> some View {
    ScrollViewReader { list in
      content
        .onChange(of: store.unread.worktree) { _, worktree in
          if let worktree { withAnimation { list.scrollTo(worktree, anchor: .center) } }
        }
    }
    .sheet(isPresented: $store.unread.isShown.sending(\.unread.shownChanged)) { UnreadView(store: store) }
    .sheet(item: $store.pullRequests.shown.sending(\.pullRequests.shownChanged)) { _ in PullRequestView(store: store) }
    .sheet(item: $store.chatStart.shown.sending(\.chatStart.shownChanged)) { ChatStartView(store: store, place: $0) }
  }
}

extension View {
  /// Puts the worktree's pull request under its row, and marks the row a notification led to.
  func worktreeNews(_ worktree: WorktreeContent) -> some View { modifier(WorktreeNewsRow(worktree: worktree)) }
}

private struct WorktreeNewsRow: ViewModifier {
  let worktree: WorktreeContent
  @Environment(\.tabCommands) private var commands

  func body(content: Content) -> some View {
    let isMarked = commands?.isMarked(worktree.place) == true
    VStack(alignment: .leading, spacing: 4) {
      content
        .accessibilityAddTraits(isMarked ? .isSelected : [])
      if let pullRequest = worktree.pullRequest {
        let hasProblem = commands?.pullRequestFailed(worktree.place) == true
        Button {
          commands?.showPullRequest(worktree.place)
        } label: {
          Label("\(pullRequest.number) \(pullRequest.state)", systemImage: "arrow.triangle.pull")
          if hasProblem { Image(systemName: "exclamationmark.triangle") }
        }
        .font(.subheadline)
        .buttonStyle(.borderless)
        .accessibilityLabel(
          "Pull request \(pullRequest.number) of \(worktree.name): \(pullRequest.state)"
            + (hasProblem ? ", the last request failed" : "")
        )
        .help("Show pull request \(pullRequest.number)")
      }
    }
    .id(worktree.place)
    .listRowBackground(isMarked ? Color(uiColor: .systemGray).opacity(0.35) : nil)
  }
}
