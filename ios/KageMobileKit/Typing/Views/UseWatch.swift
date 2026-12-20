import SwiftUI
import UIKit

/// Tells that the app is being used: touched, scrolled or typed into, whatever that was for. It takes nothing.
final class UseWatch: UIGestureRecognizer {
  private static let shortestPause: TimeInterval = 1

  private let used: () -> Void
  private var lastTold: TimeInterval?

  init(_ used: @escaping () -> Void) {
    self.used = used
    super.init(target: nil, action: nil)
    cancelsTouchesInView = false
    delaysTouchesEnded = false
  }

  nonisolated deinit {}

  override func shouldReceive(_ event: UIEvent) -> Bool {
    if Self.isUse(event.type), lastTold.map({ event.timestamp - $0 >= Self.shortestPause }) ?? true {
      lastTold = event.timestamp
      used()
    }
    return false
  }

  private static func isUse(_ kind: UIEvent.EventType) -> Bool {
    switch kind {
    case .touches, .scroll, .transform, .presses: true
    default: false
    }
  }
}

/// Watches the window it is in for use.
struct UseWatching: UIViewRepresentable {
  let used: () -> Void

  func makeUIView(context: Context) -> WatchingView { WatchingView(UseWatch(used)) }

  func updateUIView(_ view: WatchingView, context: Context) {}

  final class WatchingView: UIView {
    private let watch: UseWatch

    init(_ watch: UseWatch) {
      self.watch = watch
      super.init(frame: .zero)
      isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    nonisolated deinit {}

    override func willMove(toWindow next: UIWindow?) {
      super.willMove(toWindow: next)
      window?.removeGestureRecognizer(watch)
      next?.addGestureRecognizer(watch)
    }
  }
}
