import AppKit
import SwiftUI

/// Gives the preview the keyboard when its content is clicked, and closes it on
/// Esc from then on. AppKit, because the text and PDF views in it keep both from
/// SwiftUI's focus.
struct FilePreviewKeyboard: NSViewRepresentable {
  let onEscape: () -> Void

  func makeNSView(context: Context) -> FilePreviewKeyboardView {
    FilePreviewKeyboardView()
  }

  func updateNSView(_ view: FilePreviewKeyboardView, context: Context) {
    view.onEscape = onEscape
  }
}

final class FilePreviewKeyboardView: NSView {
  private static let escapeKeyCode: UInt16 = 53

  var onEscape: () -> Void = {}
  private var monitor: Any?
  private var pressBeganInside = false

  nonisolated deinit {
    MainActor.assumeIsolated {
      stopMonitoring()
    }
  }

  override var acceptsFirstResponder: Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    stopMonitoring()
    guard window != nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp]) {
      [weak self] event in
      guard let self, event.window === window else { return event }
      return handle(event) ? nil : event
    }
  }

  private func stopMonitoring() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }

  private func handle(_ event: NSEvent) -> Bool {
    switch event.type {
    case .leftMouseDown:
      pressBeganInside = areaInWindow.contains(event.locationInWindow)
      return false
    case .leftMouseUp:
      if pressBeganInside { takeKeyboard(clickedAt: event.locationInWindow) }
      pressBeganInside = false
      return false
    default:
      guard event.keyCode == Self.escapeKeyCode, hasKeyboardInside else { return false }
      onEscape()
      return true
    }
  }

  /// A button keeps the keyboard where it is, and a text view took it already.
  private func takeKeyboard(clickedAt point: CGPoint) {
    guard areaInWindow.contains(point), !hasKeyboardInside else { return }
    if window?.contentView?.hitTest(point) is NSControl { return }
    window?.makeFirstResponder(self)
  }

  /// A field editor belongs to a find bar, whose own Esc comes first.
  private var hasKeyboardInside: Bool {
    guard let responder = window?.firstResponder as? NSView, (responder as? NSText)?.isFieldEditor != true else {
      return false
    }
    if responder === self { return true }
    return areaInWindow.insetBy(dx: -1, dy: -1).contains(responder.convert(responder.visibleRect, to: nil))
  }

  private var areaInWindow: CGRect { convert(bounds, to: nil) }
}
