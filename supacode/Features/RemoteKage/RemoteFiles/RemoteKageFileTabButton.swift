import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// A file tab in a remote worktree's strip, drawn like the host's tabs beside it.
struct RemoteKageFileTabButton: View {
  let tab: RemoteKageFileTab
  let chrome: (any TabChrome)?
  let isSelected: Bool
  let hostName: String
  let select: () -> Void
  let close: () -> Void
  @State private var isHovering = false

  var body: some View {
    Button(action: select) {
      HStack(spacing: 4) {
        Image(systemName: "doc.text")
          .imageScale(.small)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
        Text(tab.name)
          .appFont(.callout)
          .lineLimit(1)
        chrome?.accessory
        Button(action: close) {
          Image(systemName: "xmark")
            .imageScale(.small)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .opacity(isHovering || isSelected ? 1 : 0)
        .accessibilityLabel("Close \(tab.name)")
        .help("Close \(tab.name) on this Mac")
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background {
        if isSelected {
          RoundedRectangle(cornerRadius: 6).fill(.quaternary)
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .help("\(tab.fileURL.path(percentEncoded: false)) on \(hostName)")
    .contextMenu {
      Button("Close Tab", systemImage: "xmark", action: close)
        .help("Close this file on this Mac")
    }
  }
}

/// Asks before a file tab closes, as a local tab does.
struct RemoteKageFileTabCloseAlert: ViewModifier {
  let pending: RemoteKageFileTabClose?
  let answer: (RemoteKageFileTabClose.Answer) -> Void

  func body(content: Content) -> some View {
    content.alert(
      "Close Tab?",
      isPresented: Binding(get: { pending != nil }, set: { if !$0 { answer(.cancel) } }),
      presenting: pending
    ) { pending in
      if pending.discardsUnsavedWork {
        Button("Save & Close") { answer(.saveAndClose) }
        Button("Discard Changes", role: .destructive) { answer(.close) }
      } else {
        Button("Close", role: .destructive) { answer(.close) }
      }
      Button("Cancel", role: .cancel) { answer(.cancel) }
    } message: { pending in
      Text(pending.message)
    }
  }
}
