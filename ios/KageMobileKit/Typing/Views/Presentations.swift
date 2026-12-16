import UIKit

/// What the app shows over a view, whoever presented it: a sheet, a popover, an alert, a picker or a menu, which UIKit
/// all presents, or ``CoverWindow``.
@MainActor
enum Presentations {
  static func cover(_ view: UIView) -> Bool {
    guard let window = view.window, let root = window.rootViewController else { return false }
    let windows = window.windowScene?.windows ?? []
    return windows.contains { ($0 as? CoverWindow)?.covered === window && !$0.isHidden } || covers(view, from: root)
  }

  private static func covers(_ view: UIView, from controller: UIViewController) -> Bool {
    if let presented = controller.presentedViewController, controller.parent?.presentedViewController !== presented,
      !view.isDescendant(of: presented.view) || covers(view, from: presented)
    {
      return true
    }
    return controller.children.contains { covers(view, from: $0) }
  }
}

/// Calls back each time the main run loop is about to sleep, so after whatever presented or dismissed something.
/// UIKit tells nobody but the presenter about that.
@MainActor
final class MainLoopPasses {
  private let observer: CFRunLoopObserver?

  init(_ passed: @escaping @MainActor () -> Void) {
    observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeTimers.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0
    ) { _, _ in
      MainActor.assumeIsolated(passed)
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }

  nonisolated deinit { MainActor.assumeIsolated { CFRunLoopObserverInvalidate(observer) } }
}
