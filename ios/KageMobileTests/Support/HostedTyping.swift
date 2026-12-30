import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

/// The app as the device shows it, over the whole screen, with the first session open and ready to be typed into.
@MainActor
final class HostedTyping {
  let phone: TypingPhone
  let window: ShownWindow
  /// The device shows one app at a time: the next one takes the place of the last.
  private static var shown: UIWindow?

  private let scene = AppWithMac.Scene(.active)

  init(opened: Bool = true) async throws {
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
    if opened { try await open() }
  }

  /// Both Macs' sides of typing open, so the next key is written.
  func open() async throws {
    await phone.openTyping()
    try #require(phone.content.isReady)
    try #require(await window.becomes { self.window.first(ComposeTextView.self) != nil })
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

  /// The page of the first Mac's project, which lists shells too, with the keys on its first tab.
  func focusesTheFirstTabOfItsProject() async throws {
    let page = SessionListPage.project(ProjectPlace(mac: phone.studio.id, project: "/app"))
    await phone.send(.projects(.sessionList(.pagesChanged([page]))))
    try #require(await window.becomes { AccessibilityClient(self.window).labels.contains { $0.contains("zsh") } })
    _ = try terminal().resignFirstResponder()
    try press(.tab)
    try #require(await window.becomes { isListFocused }, "no tab takes the focus")
  }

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

  func isUncoveredByEscape() async throws -> Bool {
    try press(.escape)
    return await isUncovered()
  }
}
