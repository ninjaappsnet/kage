import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// Pulled in from the edge the list of sessions lies over the chat, on an iPad and on the widest phones on their side.
/// A card under it isn't on the screen with nothing over it.
@MainActor
@Suite(.serialized, .enabled("a screen wide enough for the list and the chat") { await ShownCard.isWide })
struct ListOverCardTests {
  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aCardUnderTheListTakesNoTapAndStartsItsTimesAnewOnceTheListIsGone(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.bringsIntoSight(button)
      await card.settlesAgain()
      try #require(card.isOn(button.label), "\(button.label) is off before: \(card.allowPlaces)")
      try await card.pullsTheListOver()
      #expect(card.allowing?.view == nil, "the card counts as in sight under the list")
      #expect(!card.isOn(button.label), "\(button.label) stays on under the list")
      await card.settlesAgain()
      #expect(!card.isOn(button.label), "\(button.label) comes on under the list")
      try await card.putsTheListAway()
      try await card.isOnOnlyAfterTheSettlingTime(button.label)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aCardThatCameUnderTheListIsNotSeenBeforeTheListIsGone() async throws {
    let card = try await ShownCard(answering: .withPlans())
    try card.fillsTheScreen()
    _ = try await card.chat.box()
    await card.rests()
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.pullsTheListOver()
      try await card.list([TimedButton.allowOnce.request])
      try #require(await card.app.window.becomes { card.allowing != nil })
      await card.rests()
      await card.settlesAgain()
      #expect(card.allowing?.view == nil, "the card counts as in sight under the list")
      #expect(card.allowing?.button == nil, "its lines count as shown under the list")
      #expect(!card.isOn("Allow Once"), "it can be allowed under the list")
      #expect(!card.isOn("Don't Allow"))
      #expect(try !Presentations.cover(#require(card.scrolling)), "the terminal and the search lose their keys")
      try await card.putsTheListAway()
      try await card.isOnOnlyAfterTheSettlingTime("Don't Allow")
      try await card.bringsIntoSight(.allowOnce)
      await card.settlesAgain()
      #expect(card.isOn("Allow Once"), "\(card.allowPlaces)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aPlanThatCameUnderTheListIsNotApprovedBeforeTheListIsGone() async throws {
    let card = try await ShownCard(answering: .withApprovals())
    try card.fillsTheScreen()
    _ = try await card.chat.box()
    await card.rests()
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.pullsTheListOver()
      try await card.list([TimedButton.approve.request])
      try #require(await card.app.window.becomes { card.allowing != nil })
      await card.rests()
      await card.settlesAgain()
      #expect(card.allowing?.view == nil, "the plan counts as in sight under the list")
      #expect(card.allowing?.button == nil, "its lines count as shown under the list")
      #expect(!card.isOn(TimedButton.approve.label), "it can be approved under the list")
      try await card.putsTheListAway()
      try await card.bringsIntoSight(.approve)
      await card.settlesAgain()
      #expect(card.isOn(TimedButton.approve.label), "\(card.allowPlaces)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allowed)
  func linesThatPassedUnderTheListWereNotShown(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.pullsTheListOver()
      try await card.readsDown()
      await card.rests()
      try await card.putsTheListAway()
      await card.rests()
      await card.settlesAgain()
      #expect(!card.isOn(kind.lastButton), "\(kind.lastButton) is on though its lines were under the list")
      try await card.readsDown()
      await card.settlesAgain()
      #expect(card.isOn(kind.lastButton), "\(card.allowPlaces)")
    }
  }

  /// Compared frame by frame with where the list is drawn while it comes and goes.
  @Test(.timeLimit(.minutes(2)))
  func theCardIsCoveredForAsLongAsAnyPartOfTheListLiesOverIt() async throws {
    let card = try await ShownCard.timed(.allowOnce)
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.bringsIntoSight(.allowOnce)
      let coming = try await card.watchesTheList { try await card.pullsTheListOver() }
      let going = try await card.watchesTheList { try await card.putsTheListAway() }
      try #require(going.contains { $0.isPartlyOver }, "the list goes without a way: \(going)")
      let late = coming.drop { !$0.isOver }.dropFirst(2).filter { $0.isOver && $0.isSeen }
      #expect(late.isEmpty, "seen under the list that comes: \(late)")
      let early = going.filter { $0.isOver && $0.isSeen }
      #expect(early.isEmpty, "seen under the list that goes: \(early)")
      #expect(going.last?.isSeen == true, "the card isn't seen once the list is gone")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func theListBesideTheCardCoversNothing(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    try await card.onAWideScreen {
      try await card.showsTheListOfTabs(false)
      try await card.showsTheListOfTabs(true)
      try await card.bringsIntoSight(button)
      await card.settlesAgain()
      #expect(card.allowing?.view != nil, "the card counts as covered beside the list")
      #expect(card.isOn(button.label), "\(card.allowPlaces)")
    }
  }
}

private struct ListLook: CustomStringConvertible {
  var over: CGFloat
  var width: CGFloat
  var isSeen: Bool

  var isOver: Bool { over > 1 }
  var isPartlyOver: Bool { over > 1 && over < width - 1 }
  var description: String { "\(Int(over)) of \(Int(width)), seen \(isSeen)" }
}

extension ShownCard {
  /// An iPad, or a phone that shows the list beside the chat on its side.
  static var isWide: Bool {
    get async {
      await MainActor.run {
        let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
          .fixedCoordinateSpace
        return UIDevice.current.userInterfaceIdiom == .pad || (screen?.bounds.height ?? 0) >= 926
      }
    }
  }

  fileprivate func onAWideScreen(_ body: () async throws -> Void) async throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return try await body() }
    try await onItsSide {
      try await windowSettles()
      try await body()
    }
  }

  fileprivate func bringsIntoSight(_ button: TimedButton) async throws {
    await rests()
    if button != .sendBack { try scrollToTheEnd() }
    await rests()
  }

  private var split: UISplitViewController {
    get throws { try #require(app.window.window.rootViewController.flatMap(Self.split), "no split view") }
  }

  /// As a pull from the edge does it.
  fileprivate func pullsTheListOver() async throws {
    let split = try split
    split.preferredSplitBehavior = .overlay
    split.show(.primary)
    let isOver = await app.window.becomes { ((try? listLook())?.over ?? 0) > 300 }
    let look = try listLook()
    try #require(isOver && split.displayMode == .oneOverSecondary, "\(look), \(split.displayMode.rawValue)")
    await passes()
  }

  fileprivate func putsTheListAway() async throws {
    try split.hide(.primary)
    let isGone = await app.window.becomes { (try? listLook())?.isOver == false }
    let look = try listLook()
    try #require(isGone, "the list stays: \(look)")
    await passes()
  }

  /// No time passes for the app but what the test lets pass.
  fileprivate func isOnOnlyAfterTheSettlingTime(_ label: String) async throws {
    await rests()
    #expect(!isOn(label), "\(label) is on at once")
    await app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await passes()
    #expect(!isOn(label), "\(label) is on after 699 ms")
    await app.clock.advance(by: .milliseconds(1))
    #expect(await app.window.becomes(within: 3) { isOn(label) }, "\(label) is off after 700 ms: \(allowPlaces)")
  }

  /// How far the list is drawn over the card's room.
  fileprivate func listLook() throws -> ListLook {
    let chatBegins = app.window.window.safeAreaInsets.left
    let width = try #require(split.viewController(for: .primary)?.view, "no list").bounds.width - chatBegins
    return ListLook(over: listIsDrawnTo - chatBegins, width: width, isSeen: allowing?.view != nil)
  }

  fileprivate func watchesTheList(_ change: () async throws -> Void) async throws -> [ListLook] {
    var looks: [ListLook] = []
    let calls = FrameCalls { if let look = try? listLook() { looks.append(look) } }
    let display = CADisplayLink(target: calls, selector: #selector(FrameCalls.call))
    display.add(to: .main, forMode: .common)
    defer { display.invalidate() }
    try await change()
    return looks
  }
}

@MainActor
private final class FrameCalls: NSObject {
  private let body: () -> Void

  init(_ body: @escaping () -> Void) { self.body = body }

  nonisolated deinit {}

  @objc func call() { body() }
}
