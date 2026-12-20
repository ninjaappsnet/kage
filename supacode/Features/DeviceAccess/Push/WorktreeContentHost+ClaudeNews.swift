import AppKit
import Dependencies

extension WorktreeContentHost {
  func tellClaudeNews(surfaceID: UUID, report: ProgramStatusReport) {
    @Dependency(\.claudeNewsClient) var news
    guard let tab = claudeTab(surfaceID) else { return }
    news.reported(report, tab) { self.isOnTheMacsScreen(surfaceID) }
  }

  func tellClaudeNewsPromptReturned(surfaceID: UUID) {
    @Dependency(\.claudeNewsClient) var news
    guard let tab = claudeTab(surfaceID) else { return }
    news.promptReturned(tab)
  }

  private func claudeTab(_ surfaceID: UUID) -> ClaudeTab? {
    tabID(containing: surfaceID).map { ClaudeTab(id: $0.rawValue, surface: surfaceID, title: newsTitle) }
  }

  private var newsTitle: String {
    let project = worktree.repositoryRootURL.lastPathComponent
    return worktree.name == project ? project : "\(project) · \(worktree.name)"
  }

  /// Whether the person can see the tab now. Wider than what marks a notification read: the keyboard may be elsewhere.
  func isOnTheMacsScreen(_ surfaceID: UUID) -> Bool {
    @Dependency(\.macScreenClient) var screen
    guard let layout = layout(),
      let pane = layout.panes.first(where: { $0.selectedTab?.content.id.rawValue == surfaceID })
    else { return false }
    let hasItsWindow = windowedPaneIDs().contains(pane.id)
    let isShown = hasItsWindow || (isSelected() && layout.tree.visibleLeaves().contains(pane.id))
    return isShown && screen.look(liveSurface(surfaceID)?.window).isSeen
  }
}
