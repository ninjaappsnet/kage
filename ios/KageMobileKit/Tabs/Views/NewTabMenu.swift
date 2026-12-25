import SwiftUI

struct NewTabMenu: View {
  @Environment(\.tabCommands) private var commands
  let worktree: WorktreeContent

  var body: some View {
    let menu = NewTabMenuContent(accounts: commands?.accounts(worktree.mac))
    Menu("New Tab") {
      ForEach(menu.items) { item in
        Button(item.title, systemImage: item.systemImage) { commands?.newTab(worktree.mac, worktree.id, item.kind) }
          .help(help(item))
      }
    }
    .accessibilityLabel("New Tab in \(worktree.name)")
    .help("Open a new tab in \(worktree.name)")
  }

  private func help(_ item: NewTabMenuContent.Item) -> String {
    switch item.kind {
    case .shell: "Open a shell in a new tab in \(worktree.name)"
    case .claude: "Open a new tab in \(worktree.name) running Claude"
    case .claudeAccount:
      "Open a new tab in \(worktree.name) running Claude as \(item.title.dropFirst("Claude as ".count))"
    }
  }
}
