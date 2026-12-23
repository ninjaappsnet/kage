import Foundation

extension AppFeature.State {
  func ownsSurface(_ surfaceID: UUID) -> Bool {
    terminals.layouts.contains { $0.layout.tab(containingContent: ContentID(rawValue: surfaceID)) != nil }
  }

  /// The folder of the tab's worktree on this Mac, nil for a tab of another machine.
  func projectFolder(ofSurface surfaceID: UUID) -> String? {
    let layout = terminals.layouts.first { $0.layout.tab(containingContent: ContentID(rawValue: surfaceID)) != nil }
    return repositories.worktree(for: layout?.id)?.localWorkingDirectory?.path(percentEncoded: false)
  }
}
