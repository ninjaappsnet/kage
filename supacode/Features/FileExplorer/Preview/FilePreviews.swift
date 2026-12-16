import Foundation

/// One `FilePreview` per worktree, so a worktree left and shown again still
/// previews its file. Outlives the views: they come and go with the selection.
@MainActor
final class FilePreviews {
  enum Scope: Hashable {
    case local(Worktree.ID)
    /// The session is part of it: an edited host is read over a new one.
    case remote(RemoteKageSelection, session: ObjectIdentifier)

    static func remote(_ selection: RemoteKageSelection, source: RemoteFileSystemSource) -> Self {
      .remote(selection, session: ObjectIdentifier(source.session))
    }

    fileprivate func isSameWorktree(as other: Self) -> Bool {
      switch (self, other) {
      case (.local(let worktree), .local(let otherWorktree)): worktree == otherWorktree
      case (.remote(let selection, _), .remote(let otherSelection, _)): selection == otherSelection
      case (.local, .remote), (.remote, .local): false
      }
    }
  }

  static let shared = FilePreviews()

  private var previews: [Scope: FilePreview] = [:]
  private let clock: any Clock<Duration>

  nonisolated deinit {}

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  func preview(
    for scope: Scope,
    source: any FileSystemSource,
    openTab: @escaping (URL) -> Bool
  ) -> FilePreview {
    if let preview = previews[scope] {
      preview.openTab = openTab
      return preview
    }
    previews = previews.filter { !$0.key.isSameWorktree(as: scope) }
    let preview = FilePreview(source: source, clock: clock, openTab: openTab)
    previews[scope] = preview
    return preview
  }

  func preview(
    for selection: RemoteKageSelection,
    source: RemoteFileSystemSource,
    openTab: @escaping (URL) -> Void
  ) -> FilePreview {
    preview(for: .remote(selection, source: source), source: source) { url in
      openTab(url)
      return true
    }
  }

  func preview(for worktree: Worktree, terminals: WorktreeTerminalManager) -> FilePreview {
    preview(for: .local(worktree.id), source: LocalFileSystemSource()) { [weak terminals] url in
      terminals?.openFileInViewerTab(url, in: worktree) ?? false
    }
  }
}
