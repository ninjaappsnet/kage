import Foundation

/// The subagents that run under a Claude session, as far as the session's own reports say, longest running first.
nonisolated struct ClaudeSubagents: Equatable, Sendable {
  private struct Subagent: Equatable, Sendable {
    let id: String
    var description: String?
  }

  private var running: [Subagent] = []

  var descriptions: [String?] { running.map(\.description) }

  mutating func works(_ id: String, description: String?) {
    if let index = running.firstIndex(where: { $0.id == id }) {
      running[index].description = description
    } else {
      running.append(Subagent(id: id, description: description))
    }
  }

  mutating func ended(_ id: String) {
    running.removeAll { $0.id == id || $0.id.hasPrefix(id + "/") }
  }
}

/// Whoever prints Kage's state sees how many there are, never what they do.
nonisolated extension ClaudeSubagents: CustomReflectable, CustomStringConvertible {
  var customMirror: Mirror { Mirror(self, children: ["count": running.count]) }
  var description: String { "ClaudeSubagents(count: \(running.count))" }
}
