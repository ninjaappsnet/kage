import AppKit
import Foundation

/// Turns clicks and keys in the explorer into selection, preview and tabs.
@MainActor
@Observable
final class FileExplorerBrowser {
  struct ScrollTarget: Equatable {
    let url: URL
    let sequence: Int
  }

  @ObservationIgnored let model: FileExplorerModel
  @ObservationIgnored let preview: FilePreview
  @ObservationIgnored private var lastClickedURL: URL?

  /// The row a key moved to; clicked rows are on screen already.
  private(set) var scrollTarget: ScrollTarget?

  nonisolated deinit {}

  init(model: FileExplorerModel, preview: FilePreview) {
    self.model = model
    self.preview = preview
  }

  /// Only mouse buttons count clicks: AppKit raises for any other event.
  static func clickCount(of event: NSEvent?) -> Int {
    switch event?.type {
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
      event?.clickCount ?? 1
    default:
      1
    }
  }

  /// The first click of a double-click already previews; the second, on the same
  /// row, opens the tab.
  func click(_ node: FileExplorerNode, clickCount: Int) {
    let isDoubleClick = clickCount > 1 && lastClickedURL == node.url
    lastClickedURL = node.url
    model.select(node)
    if node.isDirectory {
      preview.stopResting()
      model.setExpanded(node, !model.isExpanded(node.url))
    } else if isDoubleClick {
      preview.openInTab(node.url)
    } else {
      preview.show(node.url)
    }
  }

  /// Whether the key meant something here.
  func press(_ key: FileExplorerNavigation.Key) -> Bool {
    if key == .escape {
      guard preview.fileURL != nil else { return false }
      preview.close()
      return true
    }
    let step = FileExplorerNavigation.step(
      key, rows: model.rows, selected: model.selectedURL, isExpanded: model.isExpanded)
    guard let step else { return false }
    take(step)
    return true
  }

  private func take(_ step: FileExplorerNavigation.Step) {
    switch step {
    case .select(let node):
      model.select(node)
      if node.isDirectory {
        preview.stopResting()
      } else {
        preview.reach(node.url)
      }
    case .expand(let node):
      model.select(node)
      model.setExpanded(node, true)
    case .collapse(let node):
      model.select(node)
      model.setExpanded(node, false)
    case .openInTab(let node):
      preview.openInTab(node.url)
    case .stay:
      break
    }
    scrollToSelection()
  }

  private func scrollToSelection() {
    guard let url = model.selectedURL else { return }
    scrollTarget = ScrollTarget(url: url, sequence: (scrollTarget?.sequence ?? 0) + 1)
  }
}
