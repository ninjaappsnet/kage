import Dependencies
import Foundation

/// The live viewers behind remote file tabs. They outlive the worktree's view, so
/// unsaved edits survive showing anything else.
@MainActor
@Observable
final class RemoteKageFileContents {
  private(set) var contents: [RemoteKageFileTab.ID: FileViewerContent] = [:]

  @ObservationIgnored private let source: @MainActor (RemoteKageHost, _ cliPath: String?) -> any FileSystemSource

  nonisolated deinit {}

  nonisolated init(
    source: @escaping @MainActor (RemoteKageHost, _ cliPath: String?) -> any FileSystemSource = { host, cliPath in
      RemoteKageFileSessions.shared.source(for: host, reportedCLIPath: cliPath)
    }
  ) {
    self.source = source
  }

  func content(for id: RemoteKageFileTab.ID) -> FileViewerContent? {
    contents[id]
  }

  func open(_ tab: RemoteKageFileTab, on host: RemoteKageHost, cliPath: String?) {
    let content = FileViewerContent(
      id: ContentID(rawValue: tab.id), fileURL: tab.fileURL, source: source(host, cliPath))
    content.startSession(at: .fallback)
    contents[tab.id] = content
  }

  func follow(_ host: RemoteKageHost, cliPath: String?, in id: RemoteKageFileTab.ID) {
    contents[id]?.model.useSource(source(host, cliPath))
  }

  func isDirty(_ id: RemoteKageFileTab.ID) -> Bool {
    contents[id]?.model.isDirty ?? false
  }

  /// Whether nothing is left unsaved.
  func save(_ id: RemoteKageFileTab.ID) async -> Bool {
    guard let model = contents[id]?.model else { return true }
    await model.save()
    return !model.isDirty
  }

  func close(_ id: RemoteKageFileTab.ID) {
    contents.removeValue(forKey: id)?.tearDown()
  }
}

nonisolated extension RemoteKageFileContents: DependencyKey {
  nonisolated static let liveValue = RemoteKageFileContents()
  nonisolated static var testValue: RemoteKageFileContents { RemoteKageFileContents() }
}
