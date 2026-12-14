import AppKit
import SwiftUI

/// Shows a remote file tab's viewer.
struct RemoteKageFileTabView: NSViewRepresentable {
  let content: FileViewerContent

  func makeNSView(context: Context) -> RemoteKageFileTabHostView {
    RemoteKageFileTabHostView(content: content)
  }

  func updateNSView(_ view: RemoteKageFileTabHostView, context: Context) {}
}

/// Takes the keyboard when its tab comes to the front, so nothing typed reaches
/// the terminal hidden behind it.
final class RemoteKageFileTabHostView: NSView {
  private let content: FileViewerContent
  private var pendingFocus: Task<Void, Never>?

  nonisolated deinit {
    MainActor.assumeIsolated {
      pendingFocus?.cancel()
    }
  }

  init(content: FileViewerContent) {
    self.content = content
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override var acceptsFirstResponder: Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    pendingFocus?.cancel()
    guard window != nil, let viewer = content.renderer else { return }
    mount(viewer)
    pendingFocus = Task { [weak self] in
      guard !Task.isCancelled else { return }
      self?.claimFocus()
    }
  }

  private func mount(_ viewer: NSView) {
    guard viewer.superview !== self else { return }
    viewer.removeFromSuperview()
    viewer.translatesAutoresizingMaskIntoConstraints = false
    addSubview(viewer)
    NSLayoutConstraint.activate([
      viewer.leadingAnchor.constraint(equalTo: leadingAnchor),
      viewer.trailingAnchor.constraint(equalTo: trailingAnchor),
      viewer.topAnchor.constraint(equalTo: topAnchor),
      viewer.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  private func claimFocus() {
    window?.makeFirstResponder(Self.editor(in: self) ?? self)
  }

  private static func editor(in view: NSView) -> NSTextView? {
    if let editor = view as? NSTextView, editor.isEditable { return editor }
    return view.subviews.lazy.compactMap(editor(in:)).first
  }
}
