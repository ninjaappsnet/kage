import ComposableArchitecture
import Foundation

/// The unread list over the projects, and the reads sent to the Macs.
@ObservableState
struct UnreadState: Equatable {
  var isShown = false
  /// The worktree shown for a notification whose tab is gone.
  var worktree: MacWorktree?
  var reads: [PairedMac.ID: NotificationReads] = [:]
}

@CasePathable
public enum UnreadAction: Equatable, Sendable {
  case shownChanged(Bool)
  case opened(MacWorktree, tab: MacSnapshot.Tab.ID?)
  /// Nil for every notification of the worktree.
  case markReadTapped(MacWorktree, MacSnapshot.Notification.ID?)
}

struct UnreadPresenter: Reducer {
  @Dependency(\.uuid) var uuid

  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    Reduce { state, action in
      switch action {
      case .unread(.shownChanged(let isShown)):
        state.unread.isShown = isShown
        if isShown { state.unread.worktree = nil }
        return .none

      case .unread(.opened(let place, let tab)):
        return open(place, tab, &state)

      case .unread(.markReadTapped(let place, let notification)):
        return markRead(notification, in: place, &state)

      case .typing(.delegate(.actionAnswered(let id, let result))):
        for (mac, reads) in state.unread.reads where reads.reads.contains(where: { $0.action == id }) {
          guard let asked = state.macs[id: mac] else { continue }
          let outcome = ActionOutcome(result, lockedBecause: state.typing.problem)
          state.unread.reads[mac]?.finish(
            id, outcome, isFromMac: (try? result.get()) != nil, snapshotsAsked: asked.snapshotsAsked)
        }
        return .none

      case .macs(.element(let id, .snapshotAnswered(let generation, .success(.snapshot(let snapshot))))):
        guard let mac = state.macs[id: id], mac.phase == .connected, mac.generation == generation else { return .none }
        state.unread.reads[id]?.take(snapshot, number: mac.snapshotsAsked)
        return .none

      case .tabOpened(.some):
        state.unread.worktree = nil
        return .none

      case .forgetFinished(let id, .success):
        state.unread.reads[id] = nil
        if state.unread.worktree?.mac == id { state.unread.worktree = nil }
        return .none

      default:
        return .none
      }
    }
  }

  private func open(
    _ place: MacWorktree, _ tab: MacSnapshot.Tab.ID?, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    state.unread.isShown = false
    if let tab, state.macs[id: place.mac]?.snapshot?.tab(tab) != nil {
      return .send(.tabOpened(ProjectsFeature.OpenTab(mac: place.mac, tab: tab)))
    }
    state.unread.worktree = place
    return .send(.tabOpened(nil))
  }

  private func markRead(
    _ notification: MacSnapshot.Notification.ID?, in place: MacWorktree, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    let id = uuid()
    guard state.macs[id: place.mac]?.isForgotten == false, let worktree = state.reported(place) else { return .none }
    let requests = state.unread.reads[place.mac, default: NotificationReads()].begin(id, notification, in: worktree)
    guard let first = requests.first else { return .none }
    let action = TypingAction(id: id, mac: place.mac, request: first, further: Array(requests.dropFirst()))
    return .send(.typing(.run(action)))
  }
}
