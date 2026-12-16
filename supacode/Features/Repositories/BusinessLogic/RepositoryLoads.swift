import ComposableArchitecture
import Foundation

/// What is reading worktrees right now. `RepositoriesFeature` cancels a running
/// read whenever another starts, so whoever may not cancel one asks here first.
/// Modelled in `formal/worktree-refresh/`.
@MainActor
final class RepositoryLoads {
  /// One read of the projects and their worktrees, from its start to its result.
  nonisolated struct Read: Hashable, Sendable {
    fileprivate let number: Int
    fileprivate let savesProjects: Bool
  }

  private(set) var listings = 0
  private var remoteReads = 0
  private var listsAgain = false
  private var goneWorktreesAskedFor: Set<Worktree.ID> = []
  private var readsBegun = 0
  private var changesSince: [Read: ProjectChanges] = [:]
  private var owesSavingProjects = false

  nonisolated init() {}

  nonisolated deinit {}

  var isListing: Bool { listings > 0 }
  var isRunning: Bool { isListing || remoteReads > 0 }

  func beginListing() {
    listings += 1
    listsAgain = false
  }

  /// Whether another listing was asked for while this one ran.
  func endListing() -> Bool {
    listings -= 1
    guard !isListing else { return false }
    guard listsAgain else {
      goneWorktreesAskedFor = []
      return false
    }
    listsAgain = false
    return true
  }

  func beginRemoteRead() {
    remoteReads += 1
  }

  func endRemoteRead() {
    remoteReads -= 1
  }

  func listAgainAfterThis() {
    listsAgain = true
  }

  /// False when a listing that started after the folder went away already runs.
  func needsListing(forGone worktreeID: Worktree.ID) -> Bool {
    let isNew = goneWorktreesAskedFor.insert(worktreeID).inserted
    return isNew || !isListing
  }

  /// `savesProjects`: the read writes the saved projects before it has its result.
  func beginRead(savesProjects: Bool) -> Read {
    readsBegun += 1
    let read = Read(number: readsBegun, savesProjects: savesProjects)
    changesSince[read] = ProjectChanges()
    return read
  }

  func endRead(_ read: Read) {
    changesSince[read] = nil
  }

  func projectsRemoved(_ ids: Set<Repository.ID>) {
    for read in changesSince.keys { changesSince[read]?.remove(ids) }
  }

  func projectsAdded(_ projects: [ProjectChanges.Added]) {
    for read in changesSince.keys { changesSince[read]?.add(projects) }
  }

  /// The read's result with what the user changed since it began. It has to
  /// reach the store before the main actor does anything else.
  func deliver(_ action: RepositoriesFeature.Action, from read: Read) -> RepositoriesFeature.Action {
    switch action {
    case .repositoriesLoaded, .openRepositoriesFinished:
      guard let changes = changesSince.removeValue(forKey: read), !changes.isEmpty else { return action }
      owesSavingProjects = read.savesProjects
      return changes.applied(to: action)
    default:
      return action
    }
  }

  /// Whether the result just delivered differs from the projects its read saved.
  func takeOwedSaving() -> Bool {
    defer { owesSavingProjects = false }
    return owesSavingProjects
  }
}

nonisolated extension RepositoryLoads: DependencyKey {
  nonisolated static let liveValue = RepositoryLoads()

  nonisolated static var testValue: RepositoryLoads { RepositoryLoads() }
}

/// `RepositoriesFeature` with its worktree reads counted in `RepositoryLoads`
/// and their results corrected by what changed while they ran.
struct TrackedRepositoryLoads: Reducer {
  typealias State = RepositoriesFeature.State
  typealias Action = RepositoriesFeature.Action

  @Dependency(RepositoryLoads.self) private var loads
  @Dependency(RepositoryPersistenceClient.self) private var persistence
  private let repositories = RepositoriesFeature()

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .reloadRepositories where !state.isInitialLoadComplete && loads.isListing:
        loads.listAgainAfterThis()
        return .none

      case .reloadRepositories, .loadPersistedRepositories:
        return listing(action, &state, savesProjects: false)

      case .openRepositories:
        return listing(action, &state, savesProjects: true)

      case .removeFailedRepository(let id):
        loads.projectsRemoved([id])
        return listing(action, &state, savesProjects: true)

      case .openHomeTerminal, .addResolvedRoots:
        return read(action, &state, savesProjects: true)

      case .repositoriesRemoved(let ids, _):
        loads.projectsRemoved(Set(ids))
        return repositories.reduce(into: &state, action: action)

      case .resolveRemoteRepositories:
        loads.beginRemoteRead()
        return .concatenate(
          repositories.reduce(into: &state, action: action),
          .run { @MainActor [loads] _ in loads.endRemoteRead() }
        )

      case .repositoriesLoaded:
        return savingOwedProjects(repositories.reduce(into: &state, action: action), state)

      case .openRepositoriesFinished(let listed, let failures, _, let roots):
        loads.projectsAdded(added(listed, failures, roots, to: state))
        return savingOwedProjects(repositories.reduce(into: &state, action: action), state)

      default:
        return repositories.reduce(into: &state, action: action)
      }
    }
  }

  private func listing(_ action: Action, _ state: inout State, savesProjects: Bool) -> Effect<Action> {
    loads.beginListing()
    return .concatenate(
      read(action, &state, savesProjects: savesProjects),
      .run { @MainActor [loads] send in
        if loads.endListing() { send(.refreshWorktrees) }
      }
    )
  }

  private func read(_ action: Action, _ state: inout State, savesProjects: Bool) -> Effect<Action> {
    let read = loads.beginRead(savesProjects: savesProjects)
    return .concatenate(
      repositories.reduce(into: &state, action: action).map { [loads] action in
        MainActor.assumeIsolated { loads.deliver(action, from: read) }
      },
      .run { @MainActor [loads] _ in loads.endRead(read) }
    )
  }

  private func savingOwedProjects(_ effect: Effect<Action>, _ state: State) -> Effect<Action> {
    guard loads.takeOwedSaving() else { return effect }
    let paths = state.repositoryRoots.map { $0.standardizedFileURL.path(percentEncoded: false) }
    return .merge(effect, .run { [persistence] _ in await persistence.saveRoots(paths) })
  }

  private func added(
    _ listed: [Repository], _ failures: [RepositoriesFeature.LoadFailure], _ roots: [URL], to state: State
  ) -> [ProjectChanges.Added] {
    let shown = Set(state.repositoryRoots.map(ProjectChanges.id(of:)))
    return roots.filter { !shown.contains(ProjectChanges.id(of: $0)) }.map { root in
      let id = ProjectChanges.id(of: root)
      return ProjectChanges.Added(
        root: root, repository: listed.first { $0.id == id }, failure: failures.first { $0.rootID == id })
    }
  }
}
