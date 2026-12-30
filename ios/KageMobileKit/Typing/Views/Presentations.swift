import UIKit

/// What the app shows over a view, whoever presented it: a sheet, a popover, an alert, a picker or a menu, which UIKit
/// all presents, or ``CoverWindow``.
@MainActor
enum Presentations {
  /// Whether what stands under it may still have the keys. A card asks ``coverCard(_:)``.
  static func cover(_ view: UIView) -> Bool {
    guard let window = view.window, let root = window.rootViewController else { return false }
    let windows = window.windowScene?.windows ?? []
    return windows.contains { ($0 as? CoverWindow)?.covered === window && !$0.isHidden } || covers(view, from: root)
  }

  /// For a card and its buttons, which count only with nothing over any part of the chat: the list of sessions covers
  /// them too, from its first step over the chat until it is wholly gone. Beside the chat it covers nothing.
  static func coverCard(_ view: UIView) -> Bool { cover(view) || isUnderAColumn(view) }

  private static func isUnderAColumn(_ view: UIView) -> Bool {
    let responders = sequence(first: view as UIResponder, next: \.next)
    guard let split = responders.lazy.compactMap({ $0 as? UISplitViewController }).first, !split.isCollapsed,
      let window = view.window, let chat = split.viewController(for: .secondary)?.view
    else { return false }
    let room = chat.convert(chat.bounds.inset(by: chat.safeAreaInsets), to: window)
    return [UISplitViewController.Column.primary, .supplementary].contains { column in
      guard let list = split.viewController(for: column)?.view, list.window === window, !list.isHidden else {
        return false
      }
      return drawnFrame(of: list, in: window).intersection(room).width > 1
    }
  }

  /// Where it is on the screen now, also on its way in an animation.
  private static func drawnFrame(of view: UIView, in window: UIWindow) -> CGRect {
    guard let drawn = view.layer.presentation(), let screen = window.layer.presentation() else {
      return view.convert(view.bounds, to: window)
    }
    return drawn.convert(drawn.bounds, to: screen)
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
