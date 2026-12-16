import Foundation

/// The items of the New Tab menu of a worktree.
struct NewTabMenuContent: Equatable {
  struct Item: Equatable, Identifiable {
    var id: String
    var title: String
    var systemImage: String
    var kind: NewTabKind
  }

  var items: [Item]

  init(accounts: [MacSnapshot.ClaudeAccount]?) {
    var items = [
      Item(id: "shell", title: "Shell", systemImage: "terminal", kind: .shell),
      Item(id: "claude", title: "Claude", systemImage: "sparkles", kind: .claude),
    ]
    let named = (accounts ?? []).filter { !$0.id.isEmpty }
    if named.count >= 2 {
      items += named.map {
        Item(
          id: "claude-\($0.id)", title: "Claude as \($0.name)", systemImage: "person.crop.circle",
          kind: .claudeAccount($0.id))
      }
    }
    self.items = items
  }
}
