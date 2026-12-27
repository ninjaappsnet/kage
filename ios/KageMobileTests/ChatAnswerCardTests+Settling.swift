import Combine
import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension ShownCard {
  private var window: UIWindow { app.window.window }

  var isSettled: Bool? { app.state.projects.chatAnswer.card?.isSettled }

  /// The app over the whole screen, so an iPad shows its list of tabs beside the chat.
  func fillsTheScreen() throws {
    let scene = try #require(window.windowScene)
    window.frame = scene.effectiveGeometry.coordinateSpace.bounds
  }

  var isBesideTheList: Bool { window.traitCollection.horizontalSizeClass == .regular }

  func ownWords() async throws -> UITextView {
    let field = { window.all(UITextView.self).first { !($0 is ComposeTextView) } }
    try #require(await app.window.becomes { field() != nil }, "the card has no field for own words")
    return try #require(field())
  }

  func staysSettled() async -> Bool { await !app.window.becomes(within: 1) { isSettled != true } }

  func opensTheTabsMenu() async -> Bool { await reader.barMenuItem("Close Tab", inMenuOf: "Tab Options") != nil }

  func closesTheTabsMenu() {
    for control in window.all(UIControl.self) { control.contextMenuInteraction?.dismissMenu() }
  }
}

/// The keyboard on the screen, not only the bar a hardware keyboard has. A simulator that has seen a hardware keyboard
/// keeps the one on the screen away until it is told not to, so a test says which of the two it is about.
@MainActor
final class ScreenKeyboard {
  private static let staysAway = "automaticMinimizationEnabled"

  private(set) var isUp = false
  private(set) var top = CGFloat.infinity
  /// It was told to come or go and isn't there yet.
  private(set) var isMoving = false
  var whereItIs: String { "top \(top), moving \(isMoving)" }
  private var changes: [AnyCancellable] = []
  private let system: NSObject
  private let stayedAway: Any?

  init(staysAway: Bool = false) throws {
    let keyboards = try #require(NSClassFromString("UIKeyboardImpl") as? NSObject.Type)
    let shared = keyboards.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue()
    system = try #require(shared as? NSObject)
    stayedAway = system.value(forKey: Self.staysAway)
    system.setValue(staysAway, forKey: Self.staysAway)
    let center = NotificationCenter.default
    changes = [
      center.publisher(for: UIResponder.keyboardDidShowNotification).sink { [weak self] shown in
        let frame = shown.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        MainActor.assumeIsolated {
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
  }

  nonisolated deinit { MainActor.assumeIsolated { system.setValue(stayedAway, forKey: Self.staysAway) } }
}

/// The card's slot, which SwiftUI builds anew each time the count grows.
private struct RebuiltSlot: View {
  @MainActor @Observable
  final class Count {
    var value = 0

    nonisolated deinit {}
  }

  let projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  let count: Count

  var body: some View { ChatAnswerSlot(projects: projects, tab: tab, onOpenTerminal: {}).id(count.value) }
}

extension ChatAnswerCardTests {
  @Test(.timeLimit(.minutes(1)))
  func ownWordsTypedWithTheKeyboardUpAreSentAfterTheSettlingTime() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    if card.isBesideTheList {
      try #require(await card.reader.finds("Add Mac") != nil, "no list of sessions: \(card.reader.labels)")
    }
    field.insertText("Teal")
    #expect(await card.shows("Which colour? Teal"), "\(card.reader.labels)")
    #expect(await card.isEnabled("Send to Claude") == false, "it takes a tap before it settled")
    await card.settle()
    #expect(await card.app.window.becomes { card.isSettled == true }, "the keyboard keeps the card from settling")
    #expect(await card.isEnabled("Send to Claude") == true)
    field.insertText(" or green")
    #expect(await card.staysSettled(), "typing makes the card wait again")
    #expect(field.isFirstResponder && keyboard.isUp)
    #expect(await card.isEnabled("Send to Claude") == true)
  }

  @Test(.timeLimit(.minutes(1)))
  func aSettledCardUnderAMenuWaitsTheSettlingTimeAgainOnceTheMenuIsClosed() async throws {
    let card = try await ShownCard()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Red")
    await card.settle()
    try #require(await card.app.window.becomes { card.isSettled == true })
    try #require(await card.opensTheTabsMenu(), "\(card.reader.labels)")
    #expect(await card.app.window.becomes { card.isSettled == false }, "it stays settled under the menu")
    await card.settle()
    #expect(await !card.app.window.becomes(within: 0.5) { card.isSettled == true }, "it settled under the menu")
    card.closesTheTabsMenu()
    let root = try #require(card.app.window.window.rootViewController)
    try #require(await card.app.window.becomes { root.presentedViewController == nil })
    _ = await card.app.window.becomes(within: 0.5) { false }
    #expect(card.isSettled == false, "it takes a tap as soon as the menu is closed")
    await card.settle()
    #expect(await card.app.window.becomes { card.isSettled == true }, "it never settles again")
    #expect(await card.isEnabled("Send to Claude") == true)
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardWhoseViewIsBuiltAnewSettlesAgainEachTime() async throws {
    let card = try await ShownCard()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Red")
    let tab = try #require(card.app.state.projects.openTab)
    let projects = card.app.store.scope(state: \.projects, action: \.projects)
    let count = RebuiltSlot.Count()
    card.app.window.window.rootViewController = UIHostingController(
      rootView: RebuiltSlot(projects: projects, tab: tab, count: count))
    for _ in 0..<3 {
      _ = await card.app.window.becomes(within: 0.1) { false }
      for _ in 0..<3 where card.isSettled == false {
        await card.settle()
        _ = await card.app.window.becomes(within: 0.5) { card.isSettled == true }
      }
      #expect(card.isSettled == true, "the card never settles in view \(count.value)")
      count.value += 1
    }
  }
}
