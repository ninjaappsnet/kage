import Foundation

/// What happened to this Mac's projects since a read of them began. The read
/// knows nothing of it, so its result would bring a removed project back and
/// drop an added one.
/// Modelled in `formal/worktree-refresh/`.
nonisolated struct ProjectChanges {
  struct Added {
    var root: URL
    var repository: Repository?
    var failure: RepositoriesFeature.LoadFailure?
  }

  private var removed: Set<Repository.ID> = []
  private var added: [Added] = []

  var isEmpty: Bool { removed.isEmpty && added.isEmpty }

  mutating func remove(_ ids: Set<Repository.ID>) {
    removed.formUnion(ids)
    added.removeAll { ids.contains(Self.id(of: $0.root)) }
  }

  mutating func add(_ projects: [Added]) {
    let ids = Set(projects.map { Self.id(of: $0.root) })
    added.removeAll { ids.contains(Self.id(of: $0.root)) }
    added += projects
  }

  func applied(to action: RepositoriesFeature.Action) -> RepositoriesFeature.Action {
    switch action {
    case .repositoriesLoaded(let repositories, let failures, let roots, let animated):
      let missing = missing(from: roots)
      return .repositoriesLoaded(
        kept(repositories) + missing.compactMap(\.repository),
        failures: kept(failures) + missing.compactMap(\.failure),
        roots: kept(roots) + missing.map(\.root),
        animated: animated)
    case .openRepositoriesFinished(let repositories, let failures, let invalidRoots, let roots):
      let missing = missing(from: roots)
      return .openRepositoriesFinished(
        kept(repositories) + missing.compactMap(\.repository),
        failures: kept(failures) + missing.compactMap(\.failure),
        invalidRoots: invalidRoots,
        roots: kept(roots) + missing.map(\.root))
    default:
      return action
    }
  }

  static func id(of root: URL) -> Repository.ID {
    RepositoryID(root.standardizedFileURL.path(percentEncoded: false))
  }

  private func missing(from roots: [URL]) -> [Added] {
    let read = Set(kept(roots).map(Self.id(of:)))
    return added.filter { !read.contains(Self.id(of: $0.root)) }
  }

  private func kept(_ repositories: [Repository]) -> [Repository] {
    repositories.filter { !removed.contains($0.id) }
  }

  private func kept(_ failures: [RepositoriesFeature.LoadFailure]) -> [RepositoriesFeature.LoadFailure] {
    failures.filter { !removed.contains($0.rootID) }
  }

  private func kept(_ roots: [URL]) -> [URL] {
    roots.filter { !removed.contains(Self.id(of: $0)) }
  }
}
