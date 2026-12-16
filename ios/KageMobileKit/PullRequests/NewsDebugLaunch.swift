#if DEBUG
  import ComposableArchitecture
  import Foundation

  /// Opens the unread list or a pull request when the app starts, so that a script can look at them without tapping.
  public enum NewsDebugLaunch {
    /// The value is the worktree whose notification to mark as read, as the list names it, "worktree|<name>" to show
    /// that worktree, or anything else to only show the list.
    static let unreadKey = "KageDebugUnread"
    /// The value is "<worktree>" or "<worktree>|<action>".
    static let pullRequestKey = "KageDebugPullRequest"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      let environment = ProcessInfo.processInfo.environment
      if let worktree = environment[unreadKey] {
        for await projects in store.publisher.projects.values {
          let items = UnreadContent(projects).macs.flatMap(\.items)
          guard !items.isEmpty else { continue }
          store.send(.projects(.unread(.shownChanged(true))))
          if let item = items.first(where: { $0.worktree == worktree }) {
            store.send(.projects(.unread(.markReadTapped(item.place, item.id))))
          }
          if let item = items.first(where: { "worktree|" + $0.worktree == worktree }) {
            store.send(.projects(.unread(.opened(item.place, tab: nil))))
          }
          return
        }
      }
      let parts = (environment[pullRequestKey] ?? "").split(separator: "|").map(String.init)
      guard let name = parts.first else { return }
      for await projects in store.publisher.projects.values {
        guard let (place, pullRequest) = pullRequest(of: name, in: projects) else { continue }
        store.send(.projects(.pullRequests(.shownChanged(place))))
        if let action = parts.dropFirst().first.flatMap(DevicePullRequestAction.init(rawValue:)) {
          let ask = PullRequestsAction.Ask(
            place: place, number: pullRequest.number, sigil: pullRequest.numberSigil, action: action)
          store.send(.projects(.pullRequests(.tapped(ask))))
        }
        return
      }
    }

    private static func pullRequest(
      of name: String, in projects: ProjectsFeature.State
    ) -> (MacWorktree, ForgePullRequest)? {
      for mac in projects.shownMacs {
        for worktree in (mac.snapshot?.repositories ?? []).flatMap(\.worktrees) where worktree.name == name {
          guard let pullRequest = worktree.news.pullRequest else { continue }
          return (MacWorktree(mac: mac.id, worktree: worktree.id), pullRequest)
        }
      }
      return nil
    }
  }
#endif
