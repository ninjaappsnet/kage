import Foundation

/// What an arrow key or Return does in the explorer, from the rows shown and the
/// selected one.
nonisolated enum FileExplorerNavigation {
  enum Key: CaseIterable, Sendable {
    case up
    case down
    case left
    case right
    case returnKey
    case escape
  }

  enum Step: Equatable, Sendable {
    case select(FileExplorerNode)
    case expand(FileExplorerNode)
    case collapse(FileExplorerNode)
    case openInTab(FileExplorerNode)
    case stay
  }

  /// nil when the key means nothing here. `isExpanded` also knows folders whose
  /// listing is still on its way, which `rows` doesn't.
  static func step(
    _ key: Key, rows: [FileExplorerRow], selected: URL?, isExpanded: (URL) -> Bool
  ) -> Step? {
    let current = currentIndex(rows: rows, selected: selected)
    switch key {
    case .up:
      guard let current else { return rows.last.map { .select($0.node) } }
      return current > 0 ? .select(rows[current - 1].node) : .stay
    case .down:
      guard let current else { return rows.first.map { .select($0.node) } }
      return current + 1 < rows.count ? .select(rows[current + 1].node) : .stay
    case .right:
      return current.map { stepIn(at: $0, rows: rows, isExpanded: isExpanded) }
    case .left:
      return current.map { stepOut(at: $0, rows: rows, isExpanded: isExpanded) }
    case .returnKey:
      guard let current, rows[current].node.url == selected else { return nil }
      let node = rows[current].node
      guard node.isDirectory else { return .openInTab(node) }
      return isExpanded(node.url) ? .collapse(node) : .expand(node)
    case .escape:
      return nil
    }
  }

  private static func stepIn(at index: Int, rows: [FileExplorerRow], isExpanded: (URL) -> Bool) -> Step {
    let row = rows[index]
    guard row.node.isDirectory else { return .stay }
    guard isExpanded(row.node.url) else { return .expand(row.node) }
    guard index + 1 < rows.count, rows[index + 1].depth > row.depth else { return .stay }
    return .select(rows[index + 1].node)
  }

  private static func stepOut(at index: Int, rows: [FileExplorerRow], isExpanded: (URL) -> Bool) -> Step {
    let row = rows[index]
    if row.node.isDirectory, isExpanded(row.node.url) { return .collapse(row.node) }
    return rows[..<index].last { $0.depth < row.depth }.map { .select($0.node) } ?? .stay
  }

  /// The selected row, or the nearest folder shown above a row that isn't.
  private static func currentIndex(rows: [FileExplorerRow], selected: URL?) -> Int? {
    guard let selected else { return nil }
    if let exact = rows.firstIndex(where: { $0.node.url == selected }) { return exact }
    let path = selected.path(percentEncoded: false)
    return rows.lastIndex { row in
      row.node.isDirectory && path.hasPrefix(row.node.url.path(percentEncoded: false))
    }
  }
}
