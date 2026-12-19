import Foundation

/// How a step of Claude's is named and drawn.
struct ChatTool: Equatable {
  var title: String
  var symbol: String

  init(_ name: String) {
    let parts = name.split(separator: "_", omittingEmptySubsequences: true).map(String.init)
    if name.hasPrefix("mcp__"), parts.count > 2 {
      (title, symbol) = (parts[1] + ": " + parts.dropFirst(2).joined(separator: " "), "puzzlepiece.extension")
    } else {
      (title, symbol) = Self.known[name] ?? (name, "wrench.and.screwdriver")
    }
  }

  private static let known: [String: (String, String)] = [
    "Bash": ("Terminal", "terminal"), "BashOutput": ("Terminal", "terminal"), "KillShell": ("Terminal", "terminal"),
    "Read": ("Read", "doc.text"), "NotebookRead": ("Read", "doc.text"), "Edit": ("Edit", "pencil"),
    "MultiEdit": ("Edit", "pencil"), "NotebookEdit": ("Edit", "pencil"), "Write": ("Write", "square.and.pencil"),
    "Grep": ("Search", "magnifyingglass"), "Glob": ("Find files", "magnifyingglass"), "LS": ("List", "folder"),
    "WebFetch": ("Web page", "globe"), "WebSearch": ("Web search", "globe"), "Task": ("Agent", "person.2"),
    "Agent": ("Agent", "person.2"), "TodoWrite": ("To-do list", "checklist"), "Skill": ("Skill", "book"),
    "AskUserQuestion": ("Question", "questionmark.bubble"), "ExitPlanMode": ("Plan", "list.bullet.clipboard"),
  ]
}
