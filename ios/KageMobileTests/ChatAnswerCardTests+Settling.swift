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
  func aKeyboardAnnouncedWithoutAHeightIsStillOnTheScreen() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    let (box, window) = (try await card.chat.box(), card.app.window)
    let keyboard = try ScreenKeyboard()
    try #require(box.becomeFirstResponder())
    try #require(await window.becomes { keyboard.isUp }, "\(keyboard.whyItIsAway(in: window.window))")
    let (top, place) = (keyboard.top, box.frameInWindow)
    ScreenKeyboard.isAnnouncedWithoutAHeight(in: window.window)
    #expect(keyboard.isUp && keyboard.top == top, "\(keyboard.whyItIsAway(in: window.window))")
    await window.waits(0.5)
    #expect(box.frameInWindow == place, "the box follows what was announced, not the keyboard")
    box.resignFirstResponder()
    #expect(await window.becomes { !keyboard.isUp })
    ScreenKeyboard.isAnnouncedWithoutAHeight(in: window.window)
    #expect(!keyboard.isUp, "it takes an announcement for a keyboard")
  }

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
