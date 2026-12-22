import SwiftUI

extension View {
  func newTabMenu(_ worktree: WorktreeContent) -> some View {
    NewTabMenuRow(worktree: worktree) { self }
  }
}

private struct NewTabMenuRow<Row: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let worktree: WorktreeContent
  @ViewBuilder let row: Row

  var body: some View {
    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    layout {
      row
      NewTabMenu(worktree: worktree)
    }
  }
}

private struct NewTabMenu: View {
  @Environment(\.tabCommands) private var commands
  let worktree: WorktreeContent

  var body: some View {
    let menu = NewTabMenuContent(accounts: commands?.accounts(worktree.mac))
    Menu {
      Section {
        Button("New Conversation", systemImage: "bubble.left.and.text.bubble.right") {
          commands?.newConversation(worktree.place)
        }
        .help("Write to a new Claude in \(worktree.name)")
      }
      ForEach(menu.items) { item in
        Button(item.title, systemImage: item.systemImage) { commands?.newTab(worktree.mac, worktree.id, item.kind) }
          .help(help(item))
      }
    } label: {
      Label("New Tab", systemImage: "plus").labelStyle(.iconOnly)
    }
    .buttonStyle(.borderless)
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
