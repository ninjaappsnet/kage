import Foundation

/// A host's file open for editing on this Mac. The host knows nothing of it.
nonisolated struct RemoteKageFileTab: Identifiable, Hashable, Sendable {
  let id: UUID
  let fileURL: URL

  init(id: UUID, fileURL: URL) {
    self.id = id
    self.fileURL = fileURL.standardizedFileURL
  }

  var name: String { fileURL.lastPathComponent }
}

/// The file tabs of one remote worktree, after the host's own tabs in its strip.
/// Their contents live in `RemoteKageFileContents`.
nonisolated struct RemoteKageFileTabs: Equatable, Sendable {
  private(set) var tabs: [RemoteKageFileTab] = []
  /// The file tab shown; nil while one of the host's tabs is.
  private(set) var frontID: RemoteKageFileTab.ID?

  var front: RemoteKageFileTab? { tabs.first { $0.id == frontID } }

  func tab(for url: URL) -> RemoteKageFileTab? {
    tabs.first { $0.fileURL == url.standardizedFileURL }
  }

  mutating func add(_ tab: RemoteKageFileTab) {
    tabs.append(tab)
    frontID = tab.id
  }

  mutating func bringToFront(_ id: RemoteKageFileTab.ID) {
    guard tabs.contains(where: { $0.id == id }) else { return }
    frontID = id
  }

  mutating func showHostTab() {
    frontID = nil
  }

  /// The neighbour of a closed front tab takes its place; after the last one the
  /// host's tab shows again.
  mutating func remove(_ id: RemoteKageFileTab.ID) {
    guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
    tabs.remove(at: index)
    guard frontID == id else { return }
    frontID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
  }
}

/// A file tab whose close awaits an answer.
nonisolated struct RemoteKageFileTabClose: Equatable, Sendable {
  enum Answer: Equatable, Sendable {
    case saveAndClose
    case close
    case cancel
  }

  let selection: RemoteKageSelection
  let tab: RemoteKageFileTab
  let discardsUnsavedWork: Bool

  var message: String {
    discardsUnsavedWork
      ? "This tab has unsaved changes. Closing without saving discards them."
      : "\(tab.name) has no unsaved changes."
  }
}
