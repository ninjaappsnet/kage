import Foundation

/// What the tab actions of the projects list have asked of the Macs and not finished.
struct TabsState: Equatable {
  enum Pending: Equatable {
    case new(PairedMac.ID)
    case start(ProjectsFeature.OpenTab)
    case close(ProjectsFeature.OpenTab)
    case fit(ProjectsFeature.OpenTab)
  }

  struct Start: Equatable {
    enum Phase: Equatable {
      case sending
      case answered(afterSnapshot: Int)
      case failed(String)
    }

    var phase = Phase.sending
  }

  var pending: [TypingAction.ID: Pending] = [:]
  var starts: [ProjectsFeature.OpenTab: Start] = [:]

  mutating func forget(_ mac: PairedMac.ID) {
    starts = starts.filter { $0.key.mac != mac }
    pending = pending.filter {
      switch $0.value {
      case .new(let pendingMac): pendingMac != mac
      case .start(let tab), .close(let tab), .fit(let tab): tab.mac != mac
      }
    }
  }
}

public enum NewTabKind: Equatable, Sendable {
  case shell
  case claude
  case claudeAccount(String)
}

/// What the lists of tabs ask for.
public enum TabsAction: Equatable, Sendable {
  case newTapped(PairedMac.ID, worktree: String, NewTabKind)
  case startTapped(ProjectsFeature.OpenTab)
  case closeTapped(ProjectsFeature.OpenTab)
  /// Fit to This Screen, with the room the screen has for the tab's session.
  case fitTapped(ProjectsFeature.OpenTab, TerminalSize)
}
