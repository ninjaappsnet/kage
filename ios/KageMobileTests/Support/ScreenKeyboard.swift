import Combine
import GameController
import Testing
import UIKit

/// The keyboard on the screen, not only the bar a hardware keyboard has. A simulator that has seen a hardware keyboard
/// keeps the one on the screen away until it is told not to, so a test says which of the two it is about.
@MainActor
final class ScreenKeyboard {
  private static let staysAway = "automaticMinimizationEnabled"

  private(set) var isUp = false
  private(set) var top = CGFloat.infinity
  /// It was told to come or go and isn't there yet.
  private(set) var isMoving = false
  private(set) var told: [String] = []
  private var changes: [AnyCancellable] = []
  private let name = UUID()

  /// What the keyboards in use asked for, the latest last. A test can let go of its own after the next test's began.
  private static var asked: [(name: UUID, staysAway: Bool)] = []

  private static var system: NSObject? {
    let keyboards = NSClassFromString("UIKeyboardImpl") as? NSObject.Type
    return keyboards?.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject
  }

  static var isKeptAway: Bool? { system?.value(forKey: staysAway) as? Bool }

  /// Without a keyboard in use it comes on the screen, as every run begins.
  private static func setsWhatWasAskedLast() {
    system?.setValue(asked.last?.staysAway ?? false, forKey: staysAway)
  }

  init(staysAway: Bool = false) throws {
    try #require(Self.system != nil)
    Self.asked.append((name, staysAway))
    Self.setsWhatWasAskedLast()
    let center = NotificationCenter.default
    changes = [
      center.publisher(for: UIResponder.keyboardDidShowNotification).sink { [weak self] shown in
        let announced = shown.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        MainActor.assumeIsolated {
          let isWithoutAHeight = announced?.height == 0
          let frame = isWithoutAHeight ? Self.onTheScreen() : announced
          if isWithoutAHeight { self?.saysThatItCameWithoutAHeight(announced, onTheScreen: frame) }
          self?.isMoving = false
          self?.isUp = (frame?.height ?? 0) > 200
          self?.top = frame?.minY ?? .infinity
        }
      },
      center.publisher(for: UIResponder.keyboardDidHideNotification).sink { [weak self] _ in
        MainActor.assumeIsolated {
          self?.isMoving = false
          self?.isUp = false
        }
      },
      center.publisher(for: UIResponder.keyboardWillShowNotification)
        .merge(with: center.publisher(for: UIResponder.keyboardWillHideNotification))
        .sink { [weak self] _ in MainActor.assumeIsolated { self?.isMoving = true } },
    ]
    changes += [
      UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
      UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification,
      UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
    ].map { name in
      center.publisher(for: name).sink { [weak self] change in
        let from = change.userInfo?[UIResponder.keyboardFrameBeginUserInfoKey] as? CGRect
        let end = change.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        MainActor.assumeIsolated { self?.writesDown(name, from: from, end: end) }
      }
    }
  }

  /// As a finger on the key that hides it.
  func hides() throws {
    let hide = NSSelectorFromString("dismissKeyboard")
    let system = try #require(Self.system)
    try #require(system.responds(to: hide), "nothing hides the keyboard")
    system.perform(hide)
  }

  /// Somebody switches a hardware keyboard on, and the field keeps the focus.
  func givesWayToAHardwareKeyboard() async throws {
    if let own = Self.asked.firstIndex(where: { $0.name == name }) { Self.asked[own].staysAway = true }
    Self.setsWhatWasAskedLast()
    try await HardwareKeyboard.attach(true)
  }

  /// Where the keyboard is, whatever was announced.
  private static func onTheScreen() -> CGRect? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var shown = scenes.compactMap(\.keyWindow).first?.rootViewController
    while let above = shown?.presentedViewController { shown = above }
    return shown?.view.map { $0.convert($0.keyboardLayoutGuide.layoutFrame, to: nil) }
  }

  private let test = Test.current?.name ?? "no test"

  /// So that every run counts how often iOS did it.
  private func saysThatItCameWithoutAHeight(_ announced: CGRect?, onTheScreen frame: CGRect?) {
    let views = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
      .flatMap { $0.all(UIView.self) }
    let typedIn = views.first(where: \.isFirstResponder)?.frameInWindow
    print(
      "KEYBOARD WITHOUT A HEIGHT in \(test): announced \(announced ?? .null), on the screen \(frame ?? .null), "
        + "typed in \(typedIn ?? .null)")
  }

  private let began = ContinuousClock.now

  private func writesDown(_ name: Notification.Name, from: CGRect?, end: CGRect?) {
    let short = name.rawValue.replacing("UIKeyboard", with: "").replacing("Notification", with: "")
    told.append("\(began.duration(to: .now)) \(short) \(from ?? .null) to \(end ?? .null)")
  }

  /// What a test that waited for it in vain says.
  func whyItIsAway(in window: UIWindow) -> String {
    let first = window.windowScene?.windows.compactMap { $0.all(UIView.self).first(where: \.isFirstResponder) }
    let settings = ["HardwareKeyboardLastSeen", "AutomaticMinimizationEnabled"].map { name in
      let value = CFPreferencesCopyAppValue(name as CFString, "com.apple.keyboard.preferences" as CFString)
      return "\(name) \(value.map { "\($0)" } ?? "not set")"
    }
    return """
      top \(top), moving \(isMoving), first responder \(first?.map { "\(type(of: $0))" } ?? []), \
      key window \(window.isKeyWindow), screen \(window.bounds.size), \
      a keyboard of the Mac \(GCKeyboard.coalesced != nil), \
      stays away \(Self.isKeptAway.map { "\($0)" } ?? "unknown"), asked \(Self.asked.map(\.staysAway)), \(settings), \
      told \(told.isEmpty ? "nothing" : told.joined(separator: "; "))
      """
  }

  nonisolated deinit {
    MainActor.assumeIsolated {
      Self.asked.removeAll { $0.name == name }
      Self.setsWhatWasAskedLast()
    }
  }
}

extension ScreenKeyboard {
  /// About once in a thousand times iOS shows the keyboard and announces it without a height.
  static func isAnnouncedWithoutAHeight(in window: UIWindow) {
    let edge = CGRect(x: 0, y: window.bounds.height, width: window.bounds.width, height: 0)
    let info = [UIResponder.keyboardFrameBeginUserInfoKey: edge, UIResponder.keyboardFrameEndUserInfoKey: edge]
    for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification] {
      NotificationCenter.default.post(name: name, object: window.windowScene?.screen, userInfo: info)
    }
  }
}
