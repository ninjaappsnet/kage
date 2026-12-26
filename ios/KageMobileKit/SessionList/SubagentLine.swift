import Foundation

/// What a session's row says of the subagents that work for it.
struct SubagentLine: Equatable {
  var count: Int
  /// In the Mac's order. Empty when the Mac names none of them, and then nothing opens.
  var names: [String]

  var words: String { count == 1 ? "1 subagent" : "\(count) subagents" }

  var more: String? { names.isEmpty || names.count >= count ? nil : "and \(count - names.count) more" }

  /// Nil when none works, or when the Mac can't tell.
  init?(_ subagents: DeviceSubagents?) {
    guard let subagents, subagents.count > 0 else { return nil }
    count = subagents.count
    let named = subagents.descriptions.filter { !$0.allSatisfy(\.isWhitespace) }
    names = Array(named.prefix(min(count, DeviceSubagents.mostDescriptions)))
  }
}

/// A row that says how many subagents work: a session on the first screen, or its tab on the project's page.
public struct SubagentsRow: Hashable, Sendable {
  var tab: ProjectsFeature.OpenTab
  /// Nil on the first screen.
  var page: ProjectPlace?
}

extension ProjectsFeature.State {
  /// Nil when the row isn't there, or says nothing of subagents.
  func subagents(in row: SubagentsRow) -> SubagentLine? {
    let tabs =
      if let page = row.page {
        sessionList.pages.contains(.project(page))
          ? ProjectPageContent(self, page)?.worktrees.flatMap(\.tabs) ?? [] : []
      } else { SessionListContent(self).macs.flatMap(\.projects).flatMap(\.sessions).map(\.tab) }
    return tabs.first { $0.id == row.tab }?.subagents
  }

  mutating func toggleSubagents(in row: SubagentsRow) {
    guard sessionList.openSubagents.remove(row) == nil, subagents(in: row)?.names.isEmpty == false else { return }
    sessionList.openSubagents.insert(row)
  }

  mutating func closeSubagentsThatAreGone() {
    let gone = sessionList.openSubagents.filter { subagents(in: $0) == nil }
    if !gone.isEmpty { sessionList.openSubagents.subtract(gone) }
  }
}
