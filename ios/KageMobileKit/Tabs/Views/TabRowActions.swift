import SwiftUI

extension View {
  func tabRowActions(_ tab: TabContent) -> some View {
    modifier(TabRowActions(tab: tab))
  }
}

private struct TabRowActions: ViewModifier {
  @Environment(\.tabCommands) private var commands
  let tab: TabContent

  func body(content: Content) -> some View {
    content
      .contextMenu { close(role: .destructive) }
      .swipeActions(edge: .trailing) { close(role: nil).tint(.red) }
  }

  private func close(role: ButtonRole?) -> some View {
    Button("Close Tab", systemImage: "xmark", role: role) { commands?.close(tab.id) }
      .help("Close \(tab.title) on the Mac")
  }
}
