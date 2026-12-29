import ComposableArchitecture
import SwiftUI
import UIKit

/// Covers everything the app shows, sheets and alerts too, by a window of its own above theirs. While it is up it takes
/// the keys of a hardware keyboard, which would otherwise go on working what it hides.
final class CoverWindow: UIWindow {
  weak var covered: UIWindow?

  init(over covered: UIWindow, in scene: UIWindowScene, showing content: UIViewController) {
    super.init(windowScene: scene)
    self.covered = covered
    windowLevel = .alert + 1
    rootViewController = content
    accessibilityViewIsModal = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  nonisolated deinit {}

  func cover(_ isUp: Bool) {
    guard isUp == isHidden else { return }
    let (center, becomesKey) = (NotificationCenter.default, UIWindow.didBecomeKeyNotification)
    if isUp {
      isHidden = false
      makeKey()
      center.addObserver(self, selector: #selector(takeKeys), name: becomesKey, object: nil)
    } else {
      center.removeObserver(self, name: becomesKey, object: nil)
      if isKeyWindow { covered?.makeKey() }
      isHidden = true
    }
  }

  @objc private func takeKeys(_ notification: Notification) {
    guard let window = notification.object as? UIWindow, !(window is CoverWindow), window.windowScene === windowScene
    else { return }
    makeKey()
  }
}

/// Put behind the app's content, it holds the cover over the window that content is in.
struct ContentCover<Content: View>: UIViewRepresentable {
  let isUp: Bool
  let isLocked: Bool
  @ViewBuilder let content: () -> Content

  func makeUIView(context: Context) -> Anchor {
    let anchor = Anchor(UIHostingController(rootView: content()))
    anchor.isUp = isUp
    anchor.isLocked = isLocked
    return anchor
  }

  func updateUIView(_ anchor: Anchor, context: Context) {
    anchor.isUp = isUp
    anchor.isLocked = isLocked
  }

  static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.remove() }

  final class Anchor: UIView {
    var isUp = false {
      didSet { cover?.cover(isUp) }
    }

    /// An alert otherwise goes away with an animation, and its words can be read until that is over.
    var isLocked = false {
      didSet {
        guard isLocked, !oldValue else { return }
        let presented = sequence(first: window?.rootViewController) { $0?.presentedViewController }.prefix { $0 != nil }
        for case let alert as UIAlertController in presented { alert.view.isHidden = true }
      }
    }

    private let content: UIViewController
    private var cover: CoverWindow?

    init(_ content: UIViewController) {
      self.content = content
      super.init(frame: .zero)
      isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    nonisolated deinit {}

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard cover?.covered !== window || window == nil else { return }
      remove()
      guard let window, let scene = window.windowScene else { return }
      let cover = CoverWindow(over: window, in: scene, showing: content)
      KeyPressWatch.on(window).alsoWatches(cover)
      cover.cover(isUp)
      self.cover = cover
    }

    func remove() {
      cover?.cover(false)
      cover?.rootViewController = nil
      cover = nil
    }
  }
}
