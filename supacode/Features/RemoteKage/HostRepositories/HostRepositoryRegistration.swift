import ComposableArchitecture
import Foundation

/// Adds a folder a viewer asked for to this host's projects the way the Home
/// Terminal button does: saved roots, a fresh load, `openRepositoriesFinished`
/// with no invalid roots (so no alert) and no selection change. One at a time,
/// so two registrations can't both read the old roots and drop each other's.
nonisolated enum HostRepositoryRegistration {
  private static let queue = SerialQueue()

  @MainActor
  static func register(id: UUID, path: String) -> Effect<AppFeature.Action> {
    @Dependency(RepositoryLoads.self) var loads
    let read = loads.beginRead(savesProjects: true)
    return .run { [loads] send in
      let outcome = await queue.run {
        @Dependency(RepositoryPersistenceClient.self) var persistence
        return await saveRoot(
          path, loadRoots: { await persistence.loadRoots() }, saveRoots: { await persistence.saveRoots($0) },
          load: { await RepositoriesFeature().loadRepositoriesData($0) })
      }
      await send(.repositories(.gitEnvironmentChanged(outcome.result.environmentError)))
      await MainActor.run {
        let finished = RepositoriesFeature.Action.openRepositoriesFinished(
          outcome.result.repositories, failures: outcome.result.failures, invalidRoots: [], roots: outcome.roots)
        send(.repositories(loads.deliver(finished, from: read)))
      }
      await send(
        .hostRepositoryOperations(.registered(id, error: outcome.loaded ? nil : "Kage couldn't read \(path).")))
    }
  }

  struct Outcome: Sendable {
    var roots: [URL]
    var result: RepositoriesFeature.RepositoriesLoadResult
    var loaded: Bool
  }

  /// Adds `path` to the saved roots and loads them. When Kage can't read it
  /// (git blocked), the saved roots are put back, so a request reported as
  /// failed never shows up later.
  static func saveRoot(
    _ path: String,
    loadRoots: () async -> [String],
    saveRoots: ([String]) async -> Void,
    load: ([URL]) async -> RepositoriesFeature.RepositoriesLoadResult
  ) async -> Outcome {
    let existing = await loadRoots()
    let isNew = !existing.contains(where: { standardized($0) == path })
    let merged = isNew ? existing + [path] : existing
    await saveRoots(merged)
    let result = await load(merged.map { URL(filePath: $0) })
    let loaded =
      result.repositories.contains { standardized($0.rootURL.path(percentEncoded: false)) == path }
      || result.failures.contains { standardized($0.rootID.rawValue) == path }
    guard !loaded, isNew else {
      return Outcome(roots: merged.map { URL(filePath: $0) }, result: result, loaded: loaded)
    }
    await saveRoots(existing)
    return Outcome(roots: existing.map { URL(filePath: $0) }, result: result, loaded: false)
  }

  static func standardized(_ path: String) -> String {
    var standardized = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
    while standardized.count > 1, standardized.hasSuffix("/") { standardized.removeLast() }
    return standardized
  }

  private actor SerialQueue {
    private var tail: Task<Void, Never>?

    func run<Value: Sendable>(_ work: @escaping @Sendable () async -> Value) async -> Value {
      let previous = tail
      let task = Task {
        await previous?.value
        return await work()
      }
      tail = Task { _ = await task.value }
      return await task.value
    }
  }
}

/// App-level wiring for adding repositories across machines: a host's
/// registration request and a viewer's "show this remote worktree".
struct RemoteRepositoryOperationsWiring: Reducer {
  typealias State = AppFeature.State
  typealias Action = AppFeature.Action

  var body: some ReducerOf<AppFeature> {
    Reduce { _, action in
      switch action {
      case .hostRepositoryOperations(.delegate(.register(let id, let path))):
        return HostRepositoryRegistration.register(id: id, path: path)
      case .remoteKage(.delegate(.selectRemote(let selection))):
        return .send(.repositories(.selectionChanged([.remoteKage(selection)], focusTerminal: true)))
      default:
        return .none
      }
    }
  }
}
