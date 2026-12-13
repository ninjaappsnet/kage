#if DEBUG
  import ComposableArchitecture
  import Foundation

  /// Opens the file browser when the app starts, so that a script can look at it without tapping.
  /// The value is "<worktree>|<path inside it>"; a path that ends in a slash is a folder.
  public enum FilesDebugLaunch {
    static let environmentKey = "KageDebugFiles"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      let parts = (ProcessInfo.processInfo.environment[environmentKey] ?? "").split(separator: "|").map(String.init)
      guard let name = parts.first else { return }
      for await projects in store.publisher.projects.values {
        guard let worktree = worktree(named: name, in: projects) else { continue }
        store.send(.projects(.filesTapped(worktree)))
        store.send(.projects(.files(.presented(.pathChanged(places(parts.dropFirst().first ?? "", in: worktree))))))
        return
      }
    }

    private static func worktree(named name: String, in projects: ProjectsFeature.State) -> FilesFeature.Worktree? {
      projects.shownMacs.lazy.flatMap { mac in
        (mac.snapshot?.repositories ?? []).flatMap(\.worktrees).compactMap { WorktreeContent($0, mac: mac.id).files }
      }.first { $0.name == name }
    }

    private static func places(_ path: String, in worktree: FilesFeature.Worktree) -> [FilesFeature.Place] {
      let names = path.split(separator: "/").map(String.init)
      return names.indices.map { index in
        FilesFeature.Place(
          path: ([worktree.path] + names[...index]).joined(separator: "/"), name: names[index],
          kind: index < names.count - 1 || path.hasSuffix("/") ? .folder : .file)
      }
    }
  }
#endif
