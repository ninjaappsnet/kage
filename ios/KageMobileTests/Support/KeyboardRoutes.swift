import Combine
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// What brings the keyboard on the screen while a card stands at its first line and its field, out of sight, has the
/// keyboard or gets it.
nonisolated enum KeyboardRoute: CaseIterable {
  case handoverByCode
  case shiftTab
  case shiftTabThenScreenKeyboard
  case shiftTabThenDetached
  case shiftTabMenuBack
  case shiftTabAlertBackOnScreen
  case screenKeyboardAfterScrollingAway
  case menuBack
  case alertBack
  case sheetBack
  case coverBack
  case turnedAfterScrollingAway

  /// It begins with a card read to its end, its field with the keyboard, and the card scrolled back to its first line.
  var readsToTheEnd: Bool {
    switch self {
    case .screenKeyboardAfterScrollingAway, .menuBack, .alertBack, .sheetBack, .coverBack, .turnedAfterScrollingAway:
      true
    case .handoverByCode, .shiftTab, .shiftTabThenScreenKeyboard, .shiftTabThenDetached, .shiftTabMenuBack,
      .shiftTabAlertBackOnScreen:
      false
    }
  }
}

nonisolated struct KeyboardRow: Equatable, CustomTestStringConvertible {
  let route: KeyboardRoute
  let hasHardware: Bool
  /// Somebody who reads to the end first types into the field there, or only gives it the keyboard.
  let types: Bool

  var testDescription: String {
    let words = route.readsToTheEnd ? (types ? ", typed" : ", nothing typed") : ""
    return "\(route), \(hasHardware ? "a" : "no") hardware keyboard\(words)"
  }

  /// Where the system takes a card that isn't held to its field, on both devices.
  static let moved =
    rows([.handoverByCode], true) + rows([.handoverByCode, .shiftTab], false)
    + rows([.menuBack, .screenKeyboardAfterScrollingAway], true, types: false)
    + rows([.screenKeyboardAfterScrollingAway, .alertBack], false, types: false)

  static let movedOnAPhone =
    rows([.shiftTabThenScreenKeyboard, .shiftTabThenDetached, .shiftTabMenuBack], true)
    + rows([.menuBack, .screenKeyboardAfterScrollingAway], true)
    + rows([.screenKeyboardAfterScrollingAway, .alertBack], false)

  static let others = [true, false].flatMap { hasHardware in
    rows(KeyboardRoute.allCases, hasHardware)
      + rows(KeyboardRoute.allCases.filter(\.readsToTheEnd), hasHardware, types: false)
  }.filter { $0.route != .turnedAfterScrollingAway && !moved.contains($0) && !movedOnAPhone.contains($0) }

  private static func rows(_ routes: [KeyboardRoute], _ hasHardware: Bool, types: Bool = true) -> [KeyboardRow] {
    routes.map { KeyboardRow(route: $0, hasHardware: hasHardware, types: types) }
  }
}

/// A long card, its field and the message box, and the ways the keyboard gets there.
@MainActor
final class CardAndKeyboard {
  let card: ShownCard
  let field: UITextView
  private let box: UITextView
  private var keyboard: ScreenKeyboard?

  init(_ kind: LongCard = .command) async throws {
    card = try await ShownCard.long(kind)
    field = try #require(card.fields.last)
    box = try await card.chat.box()
  }

  nonisolated deinit {}

  /// Everything of a route but its last step.
  func begins(_ route: KeyboardRoute, types: Bool) async throws {
    let staysAway = [.shiftTabThenScreenKeyboard, .shiftTabAlertBackOnScreen].contains(route)
    try screenKeyboard(staysAway: staysAway)
    switch route {
    case .handoverByCode, .shiftTab: try await takesTheKeyboard(box)
    case .shiftTabThenScreenKeyboard, .shiftTabThenDetached, .shiftTabMenuBack, .shiftTabAlertBackOnScreen:
      try await takesTheKeyboard(box)
      try pressesShiftTab()
      await stands()
    case .screenKeyboardAfterScrollingAway, .menuBack, .alertBack, .sheetBack, .coverBack, .turnedAfterScrollingAway:
      try await readsToTheEndAndGoesBack(types: types)
    }
  }

  func ends(_ route: KeyboardRoute) async throws {
    switch route {
    case .handoverByCode: try takes(field)
    case .shiftTab: try pressesShiftTab()
    case .shiftTabThenScreenKeyboard:
      try screenKeyboard(staysAway: false)
      field.reloadInputViews()
    case .shiftTabThenDetached: try await HardwareKeyboard.attach(false)
    case .shiftTabMenuBack, .menuBack: try await opensAndClosesTheTabsMenu()
    case .shiftTabAlertBackOnScreen:
      try screenKeyboard(staysAway: false)
      try await showsAndClosesAnAlert()
    case .screenKeyboardAfterScrollingAway:
      field.resignFirstResponder()
      await stands()
      try takes(field)
    case .alertBack: try await showsAndClosesAnAlert()
    case .sheetBack: try await showsAndClosesAFile()
    case .coverBack:
      for phase in [ScenePhase.inactive, .active] {
        card.app.enter(phase)
        await passes(0.5)
      }
    case .turnedAfterScrollingAway: try await card.turn(to: .landscapeRight)
    }
    await stands()
    await passes(2)
  }

  private func passes(_ seconds: TimeInterval) async { _ = await card.app.window.becomes(within: seconds) { false } }

  private func stands() async {
    await passes(1)
    await card.rests()
  }

  /// The one before puts the setting back first, so the setting the Simulator had is never lost.
  private func screenKeyboard(staysAway: Bool) throws {
    keyboard = nil
    keyboard = try ScreenKeyboard(staysAway: staysAway)
  }

  private func takes(_ view: UITextView) throws {
    let hasTheKeyboard = view.becomeFirstResponder()
    try #require(hasTheKeyboard)
  }

  private func takesTheKeyboard(_ view: UITextView) async throws {
    try takes(view)
    await stands()
  }

  private func pressesShiftTab() throws { try KeyPresses.press(.tab, holding: .shift, in: card.app.window.window) }

  private func readsToTheEndAndGoesBack(types: Bool) async throws {
    for _ in 0..<100 where !card.isAtItsEnd {
      try card.scroll(by: card.seen().height * 0.8)
      await card.rests()
    }
    try await takesTheKeyboard(field)
    if types { field.insertText("Use make instead.") }
    await stands()
    try #require(card.showsTheTypedLine(of: field), "the line being typed is out of sight: \(card.places)")
    try card.scrollToTheTop()
    await stands()
  }

  private func opensAndClosesTheTabsMenu() async throws {
    try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
    await passes(0.5)
    card.closesTheTabsMenu()
  }

  private func showsAndClosesAnAlert() async throws {
    let root = try #require(card.app.window.window.rootViewController)
    let alert = UIAlertController(title: "Close this tab?", message: nil, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    root.present(alert, animated: true)
    try #require(await card.app.window.becomes { root.presentedViewController?.isBeingPresented == false })
    await passes(0.5)
    alert.dismiss(animated: true)
    try #require(await card.app.window.becomes { root.presentedViewController == nil })
  }

  private func showsAndClosesAFile() async throws {
    let root = try #require(card.app.window.window.rootViewController)
    card.app.send(.projects(.namedFileTapped(.scripted("/tmp/notes.txt", on: card.app.paired.id))))
    try #require(await card.app.window.becomes { root.presentedViewController?.isBeingPresented == false })
    await passes(0.5)
    card.app.send(.projects(.named(.dismiss)))
    try #require(await card.app.window.becomes { root.presentedViewController == nil })
  }
}

/// How far a card is drawn from the line it stood at, after each pass of the main run loop, and how often the keyboard
/// came on the screen while the card's field had it.
@MainActor
final class DrawnPlaces {
  private(set) var farthestFromItsLine: CGFloat = 0
  private(set) var looks = 0
  private(set) var timesTheKeyboardCame = 0
  /// The first line in sight at each look.
  private(set) var firstLines: Set<Int> = []
  private let stood: CGFloat
  /// On a short phone the card goes below the bar when the keyboard comes: it is drawn elsewhere, at the same line.
  private var roomsBelowTheBar: Set<CGFloat>
  private var observer: CFRunLoopObserver?
  private var keyboard: AnyCancellable?

  init(of card: ShownCard, for field: UITextView) throws {
    let scroll = try #require(card.scrolling)
    (stood, roomsBelowTheBar) = (try card.offsetFromTheBar(), [scroll.adjustedContentInset.top])
    let afterTheScreenIsDrawn = 3_000_000
    observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeWaiting.rawValue, true, afterTheScreenIsDrawn
    ) { [weak self, weak scroll] _, _ in
      MainActor.assumeIsolated {
        self?.look(at: scroll)
        if let line = try? card.linesInSight().first { self?.firstLines.insert(line) }
      }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    keyboard = NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification).sink {
      [weak self, weak field] _ in
      MainActor.assumeIsolated { if field?.isFirstResponder == true { self?.timesTheKeyboardCame += 1 } }
    }
  }

  nonisolated deinit {}

  func ends() {
    if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
    (observer, keyboard) = (nil, nil)
  }

  private func look(at scroll: UIScrollView?) {
    guard let scroll, let drawn = scroll.layer.presentation()?.bounds.minY else { return }
    looks += 1
    let room = scroll.adjustedContentInset.top
    roomsBelowTheBar.insert(room)
    let places = roomsBelowTheBar.map { stood - $0 }
    let distance = max((places.min() ?? drawn) - drawn, drawn - (places.max() ?? drawn))
    farthestFromItsLine = max(farthestFromItsLine, distance, abs(scroll.contentOffset.y + room - stood))
  }
}
