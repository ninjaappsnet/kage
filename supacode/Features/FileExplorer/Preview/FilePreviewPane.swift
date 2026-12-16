import AppKit
import Sharing
import SwiftUI

/// The preview to the right of the terminal, local and remote alike. Closes with
/// its button or Esc.
struct FilePreviewPane: View {
  let preview: FilePreview
  var availableWidth: CGFloat = .infinity

  @Shared(.appStorage("filePreviewWidth")) private var storedWidth = Double(FilePreviewWidth.standard)
  @State private var width = FilePreviewWidth.standard
  @State private var dragStartWidth: CGFloat?

  var body: some View {
    if preview.fileURL != nil {
      let shownWidth = FilePreviewWidth.shown(width, available: availableWidth)
      HStack(spacing: 0) {
        resizeHandle(from: shownWidth)
        FileViewerTabView(
          model: preview.viewer,
          onClose: { withAnimation(.easeOut(duration: 0.2)) { preview.close() } },
          onOpenInTab: preview.openShownFileInTab
        )
        .frame(minWidth: 0, idealWidth: shownWidth, maxWidth: shownWidth)
        .background(FilePreviewKeyboard(onEscape: preview.close))
      }
      .onAppear { width = FilePreviewWidth.clamped(CGFloat(storedWidth)) }
      .takesDebugClicksWhileInactive()
      .accessibilityElement(children: .contain)
      .accessibilityLabel("File Preview")
    }
  }

  private func resizeHandle(from shownWidth: CGFloat) -> some View {
    ZStack {
      Divider()
      Color.clear
        .frame(width: 8)
        .contentShape(.rect)
        .onHover { hovering in
          if hovering {
            NSCursor.resizeLeftRight.push()
          } else {
            NSCursor.pop()
          }
        }
        .gesture(
          DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
              let start = dragStartWidth ?? shownWidth
              dragStartWidth = start
              width = FilePreviewWidth.dragged(from: start, by: value.translation.width)
            }
            .onEnded { _ in
              dragStartWidth = nil
              $storedWidth.withLock { $0 = Double(width) }
            }
        )
    }
    .frame(width: 8)
    .help("Drag to resize the preview")
  }
}

nonisolated enum FilePreviewWidth {
  static let minimum: CGFloat = 280
  static let maximum: CGFloat = 1400
  static let standard: CGFloat = 480

  static func clamped(_ width: CGFloat) -> CGFloat {
    min(max(width, minimum), maximum)
  }

  /// The handle is the pane's left edge: dragging it left widens the pane.
  static func dragged(from start: CGFloat, by translation: CGFloat) -> CGFloat {
    clamped(start - translation)
  }

  /// The docked explorer stands in the same room as the preview and the terminal.
  static func room(in total: CGFloat, explorerWidth: CGFloat?) -> CGFloat {
    total - (explorerWidth ?? 0)
  }

  /// At most half the room, so the terminal beside it stays usable.
  static func shown(_ width: CGFloat, available: CGFloat) -> CGFloat {
    max(minimum, min(width, available / 2))
  }
}

/// Docks the preview at the trailing edge as a safe-area inset, so the content it
/// sits beside is not wrapped.
struct FilePreviewInset: ViewModifier {
  let preview: FilePreview?
  @Shared(.appStorage("fileExplorerVisible")) private var isExplorerVisible = false
  @Shared(.appStorage("fileExplorerWidth")) private var explorerWidth = 260.0
  @State private var totalWidth: CGFloat = .infinity

  func body(content: Content) -> some View {
    content
      .safeAreaInset(edge: .trailing, spacing: 0) {
        if let preview {
          FilePreviewPane(
            preview: preview,
            availableWidth: FilePreviewWidth.room(
              in: totalWidth, explorerWidth: isExplorerVisible ? CGFloat(explorerWidth) : nil)
          )
        }
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        totalWidth = $0
      }
  }
}
