import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Lists this Mac's worktrees again when Kage comes to the front, then every
/// `intervalInFront`, and every `intervalBehind` while another app is in
/// front or Kage's main window is closed, minimised or hidden. A tick never
/// interrupts a running read.
/// Modelled in `formal/worktree-refresh/`.
struct WorktreeRefreshSchedule: Reducer {
  typealias State = AppFeature.State
  typealias Action = AppFeature.Action

  nonisolated enum Signal: Equatable, Sendable {
    case ticked
    case folderGone(Worktree.ID)
    case windowShown(Bool)
  }

  /// Nil in the state until launch, when the timer starts.
  nonisolated struct Standing: Equatable, Sendable {
    var isInFront = false
    var isWindowShown = true
    /// The selected worktree while its folder is missing, so its terminals couldn't start.
    var selectionWithoutFolder: Worktree.ID?

    var interval: Duration {
      isInFront && isWindowShown ? WorktreeRefreshSchedule.intervalInFront : WorktreeRefreshSchedule.intervalBehind
    }
  }

  nonisolated static let intervalInFront: Duration = .seconds(30)
  nonisolated static let intervalBehind: Duration = .seconds(60)

  private nonisolated enum CancelID: Hashable {
    case timer
    case folderLook
  }

  private nonisolated static let logger = SupaLogger("WorktreeRefresh")

  @Dependency(\.continuousClock) private var clock
  @Dependency(RepositoryLoads.self) private var loads
  @Dependency(WorktreeFolderClient.self) private var folders
  @Dependency(TerminalClient.self) private var terminalClient

  var body: some ReducerOf<AppFeature> {
    Reduce { state, action in
      switch action {
      case .appLaunched:
        let standing = Standing()
        state.worktreeRefresh = standing
        return timer(every: standing.interval)

      case .applicationDidBecomeActive:
        state.worktreeRefresh?.isInFront = true
        return .merge(listAtOnce(state), restartedTimer(state))

      case .applicationDidResignActive:
        state.worktreeRefresh?.isInFront = false
        return restartedTimer(state)

      case .worktreeRefresh(.windowShown(let isShown)):
        let interval = state.worktreeRefresh?.interval
        state.worktreeRefresh?.isWindowShown = isShown
        return state.worktreeRefresh?.interval == interval ? .none : restartedTimer(state)

      case .worktreeRefresh(.ticked):
        guard !loads.isRunning else { return .none }
        return .merge(.send(.repositories(.refreshWorktrees)), .send(.refreshInstalledOpenActions))

      case .worktreeRefresh(.folderGone(let worktreeID)):
        guard state.repositories.worktree(for: worktreeID)?.isMissing == false,
          loads.needsListing(forGone: worktreeID)
        else { return .none }
        Self.logger.info("The folder of \(worktreeID.rawValue) is gone; listing worktrees again")
        return listAtOnce(state)

      case .repositories(.delegate(.selectedWorktreeChanged(let worktree))):
        state.worktreeRefresh?.selectionWithoutFolder = worktree?.isMissing == true ? worktree?.id : nil
        return look(atTheFolderOf: worktree)

      case .repositories(.repositoriesLoaded), .repositories(.openRepositoriesFinished):
        return startSelectionWhoseFolderIsBack(&state)

      default:
        return .none
      }
    }
  }

  private func startSelectionWhoseFolderIsBack(_ state: inout State) -> Effect<Action> {
    let selected = state.repositories.worktree(for: state.repositories.selectedWorktreeID)
    let wasWithoutFolder = state.worktreeRefresh?.selectionWithoutFolder
    state.worktreeRefresh?.selectionWithoutFolder = selected?.isMissing == true ? selected?.id : nil
    guard let selected, !selected.isMissing, selected.id == wasWithoutFolder else { return .none }
    let shownTabs = state.terminals.layouts[id: selected.id]?.layout.panes.compactMap(\.selectedTab?.id) ?? []
    return .merge(
      .merge(shownTabs.map { .send(.terminals(.layouts(.element(id: selected.id, action: .wakeTab(id: $0))))) }),
      .run { [terminalClient] _ in
        await terminalClient.send(.ensureInitialTab(selected, runSetupScriptIfNew: false, focusing: false))
      }
    )
  }

  private func restartedTimer(_ state: State) -> Effect<Action> {
    state.worktreeRefresh.map { timer(every: $0.interval) } ?? .none
  }

  private func timer(every interval: Duration) -> Effect<Action> {
    .run { [clock] send in
      for await _ in clock.timer(interval: interval) {
        await send(.worktreeRefresh(.ticked))
      }
    }
    .cancellable(id: CancelID.timer, cancelInFlight: true)
  }

  private func listAtOnce(_ state: State) -> Effect<Action> {
    guard state.repositories.isInitialLoadComplete || !state.repositories.repositoryRoots.isEmpty else {
      return .none
    }
    guard loads.isListing else { return .send(.repositories(.refreshWorktrees)) }
    loads.listAgainAfterThis()
    return .none
  }

  private func look(atTheFolderOf worktree: Worktree?) -> Effect<Action> {
    guard let worktree, !worktree.isMissing, let folder = worktree.localWorkingDirectory else {
      return .cancel(id: CancelID.folderLook)
    }
    return .run { [folders] send in
      guard !folders.exists(folder) else { return }
      await send(.worktreeRefresh(.folderGone(worktree.id)))
    }
    .cancellable(id: CancelID.folderLook, cancelInFlight: true)
  }
}
