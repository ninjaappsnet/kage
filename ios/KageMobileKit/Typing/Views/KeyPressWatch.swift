import UIKit

/// Sees every key of a hardware keyboard go down in a window, whatever it is pressed into. UIKit repeats a held key
/// into whatever is typed into by then, and doesn't say that it was pressed for something else.
final class KeyPressWatch: UIGestureRecognizer {
  /// Counts the presses: a number says which one was the last.
  private(set) var presses = 0
  private(set) var last: UIPress?
  private var lastBegan: TimeInterval?
  private weak var first: KeyPressWatch?

  nonisolated deinit {}

  static func on(_ window: UIWindow) -> KeyPressWatch {
    if let watch = window.gestureRecognizers?.lazy.compactMap({ $0 as? KeyPressWatch }).first { return watch }
    let watch = KeyPressWatch()
    window.addGestureRecognizer(watch)
    return watch
  }

  /// What the text system writes for the last press, unless an input method makes something else of it.
  private(set) var textOfLast: String?
  private(set) var textBeforeLast: String?

  static let delete = "\u{8}"

  /// Whether what the text system writes now can come from the last press: a repeat may follow a key just let go of.
  func lastMayWrite(at now: TimeInterval = CACurrentMediaTime()) -> Bool {
    guard let last else { return false }
    let isUp = last.phase == .ended || last.phase == .cancelled
    return !isUp || now - last.timestamp < Self.longestRepeatAfterRelease
  }

  /// Has this watch count the presses into another window too, which has the keys while it is over the first one.
  func alsoWatches(_ window: UIWindow) {
    let watch = KeyPressWatch()
    watch.first = self
    window.addGestureRecognizer(watch)
  }

  override func shouldReceive(_ event: UIEvent) -> Bool {
    (first ?? self).count(event)
    return false
  }

  private func count(_ event: UIEvent) {
    for press in (event as? UIPressesEvent)?.allPresses ?? [] where press.phase == .began {
      guard press !== last || press.timestamp != lastBegan, let key = press.key, HardwareKey(key).repeats
      else { continue }
      presses += 1
      (textBeforeLast, textOfLast) = (textOfLast, Self.text(of: key))
      (last, lastBegan) = (press, press.timestamp)
    }
  }

  private static func text(of key: UIKey) -> String {
    switch key.keyCode {
    case .keyboardReturnOrEnter, .keypadEnter: "\n"
    case .keyboardDeleteOrBackspace: delete
    default: key.characters
    }
  }

  private static let longestRepeatAfterRelease: TimeInterval = 0.1
}
