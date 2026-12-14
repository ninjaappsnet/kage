import AppKit
import ComposableArchitecture

/// Tells the store whether Kage's main window is on screen. Closing only orders
/// it out, so no window ever says it will close. AppKit reports a change of
/// occlusion when a window comes to the screen; when it leaves, only if some of
/// it was seen, so a window known from then on is asked for its own visibility.
@MainActor
enum MainWindowWatch {
  @discardableResult
  static func run(_ store: StoreOf<AppFeature>, center: NotificationCenter = .default) -> any NSObjectProtocol {
    let visibility = WindowVisibility { [weak store] isShown in store?.send(.worktreeRefresh(.windowShown(isShown))) }
    return center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: nil) {
      notification in
      guard let window = notification.object as? NSWindow else { return }
      MainActor.assumeIsolated {
        guard window.identifier?.rawValue == WindowID.main else { return }
        visibility.follow(window)
      }
    }
  }
}

@MainActor
private final class WindowVisibility {
  private let report: (Bool) -> Void
  private weak var window: NSWindow?
  private var observation: NSKeyValueObservation?

  init(report: @escaping (Bool) -> Void) {
    self.report = report
  }

  nonisolated deinit {}

  func follow(_ window: NSWindow) {
    if window !== self.window {
      self.window = window
      observation = window.observe(\.isVisible) { [weak self] window, _ in
        MainActor.assumeIsolated { self?.report(window.isVisible) }
      }
    }
    report(window.isVisible)
  }
}
