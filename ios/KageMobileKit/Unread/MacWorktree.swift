import ComposableArchitecture

/// A worktree of one paired Mac.
public struct MacWorktree: Hashable, Identifiable, Sendable {
  var mac: PairedMac.ID
  var worktree: MacSnapshot.Worktree.ID

  public var id: Self { self }
}

extension ProjectsFeature.State {
  /// The unread list, a pull request, a new conversation or files cover the projects, and show their alert.
  var hasNewsOnTop: Bool {
    unread.isShown || pullRequests.shown != nil || chatStart.shown != nil || named != nil || files != nil
  }
  var alertOverNews: AlertState<ProjectsFeature.Action.Alert>? { isAllowed ? alert : nil }

  func reported(_ place: MacWorktree) -> MacSnapshot.Worktree? {
    macs[id: place.mac]?.snapshot?.worktree(place.worktree)
  }
}
