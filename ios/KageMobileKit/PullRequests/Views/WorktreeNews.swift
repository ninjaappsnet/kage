import ComposableArchitecture
import SwiftUI

/// Shows the unread list, the pull requests and a new conversation over the sessions.
struct WorktreeNews: ViewModifier {
  @Bindable var store: StoreOf<ProjectsFeature>

  func body(content: Content) -> some View {
    content
      .sheet(isPresented: $store.unread.isShown.sending(\.unread.shownChanged)) {
        UnreadView(store: store).gone(onceLocked: !store.isAllowed)
      }
      .sheet(item: $store.pullRequests.shown.sending(\.pullRequests.shownChanged)) { _ in
        PullRequestView(store: store).gone(onceLocked: !store.isAllowed)
      }
      .sheet(item: $store.chatStart.shown.sending(\.chatStart.shownChanged)) {
        ChatStartView(store: store, place: $0).gone(onceLocked: !store.isAllowed)
      }
  }
}

/// Opens the pull request of a worktree from its project's page.
struct PullRequestRow: View {
  let worktree: WorktreeContent
  let pullRequest: PullRequestMark
  @Environment(\.tabCommands) private var commands

  var body: some View {
    let hasProblem = commands?.pullRequestFailed(worktree.place) == true
    Button {
      commands?.showPullRequest(worktree.place)
    } label: {
      HStack {
        Label("Pull Request \(pullRequest.number), \(pullRequest.state)", systemImage: "arrow.triangle.pull")
        if hasProblem { Image(systemName: "exclamationmark.triangle") }
      }
      .foregroundStyle(.tint)
    }
    .hangingIconLabelsAtAccessibilitySizes()
    .accessibilityLabel(
      "Pull request \(pullRequest.number) of \(worktree.name): \(pullRequest.state)"
        + (hasProblem ? ", the last request failed" : "")
    )
    .help("Show pull request \(pullRequest.number)")
  }
}
