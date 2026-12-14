import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

/// The app as the device shows it, over the whole screen, with the first session open and unlocked for typing.
@MainActor
final class HostedTyping {
  let phone: TypingPhone
  let window: ShownWindow
  /// The device shows one app at a time: the next one takes the place of the last.
  private static var shown: UIWindow?

  private let scene = AppWithMac.Scene(.active)

  init(unlocked: Bool = true) async throws {
    Self.shown?.isHidden = true
    Self.shown?.rootViewController = nil
    let device = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    phone = try TypingPhone(isHosted: true)
    window = try ShownWindow(
      AppInScene(store: phone.store, scene: scene),
      size: device.effectiveGeometry.coordinateSpace.bounds.size)
    Self.shown = window.window
    window.window.makeKeyAndVisible()
    try #require(await window.becomes { self.phone.biometrics.isAsking })
    await phone.after { phone.biometrics.succeed() }
    await phone.connectViews()
    await phone.show(.first)
    try #require(await window.becomes { self.window.first(TerminalTypingView.self) != nil })
    if window.window.traitCollection.horizontalSizeClass == .regular {
      try #require(await window.becomes { self.focused != nil }, "The list beside the session never took the focus.")
    }
    if unlocked { try await unlock() }
  }

  func unlock() async throws {
    await phone.unlock()
    try #require(await window.becomes { self.window.first(TerminalTypingView.self)?.isUnlocked == true })
    try #require(phone.content.isReady)
  }

  func enter(_ phase: ScenePhase) { scene.phase = phase }

  private var focused: (any UIFocusItem)? { UIFocusSystem.focusSystem(for: window.window)?.focusedItem }

  nonisolated deinit {}

  var written: [String] { phone.typing.texts }

  var root: UIViewController {
    get throws { try #require(window.window.rootViewController) }
  }

  /// What is presented over the session.
  var cover: UIViewController? { window.window.rootViewController?.presentedViewController }

  func terminal() throws -> TerminalTypingView { try #require(window.first(TerminalTypingView.self)) }

  func composeBar() throws -> ComposeTextView { try #require(window.first(ComposeTextView.self)) }

  var isTerminalFocused: Bool { window.first(TerminalTypingView.self)?.isFirstResponder == true }

  func tapTerminal() throws {
    let scroll = try #require(window.first(TerminalScrollView.self))
    scroll.taps?.tapped()
    try #require(isTerminalFocused)
  }

  func press(_ key: KeyPresses.Key, holding modifier: KeyPresses.Key? = nil) throws {
    try KeyPresses.press(key, holding: modifier, in: window.window)
  }

  /// The list of tabs beside the session has the keys.
  var isListFocused: Bool { focused is UICollectionViewCell }

  func writes(_ texts: [String]) async -> Bool { await window.becomes { self.written == texts } }

  /// Something is presented, and the list of tabs beside the session has noticed.
  func isCovered() async -> Bool {
    await window.becomes(within: 30) {
      self.cover.map { !$0.isBeingPresented } == true && !(self.focused is UICollectionViewCell)
    }
  }

  /// Stays so for longer than the app and a held key's repeats take.
  func staysSo(_ condition: () -> Bool) async -> Bool {
    let changes = await window.becomes(within: 1) { !condition() }
    return !changes
  }

  func isUncovered() async -> Bool { await window.becomes { self.cover == nil } }

  /// UIKit drops a key pressed before a presentation has settled, which a busy Mac draws out.
  func isUncoveredByEscape() async throws -> Bool {
    for _ in 0..<3 where cover != nil {
      try press(.escape)
      if await window.becomes(within: 4, { self.cover?.isBeingDismissed != false }) { break }
    }
    return await isUncovered()
  }
}
