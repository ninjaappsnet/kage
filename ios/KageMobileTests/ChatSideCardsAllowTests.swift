import Testing
import UIKit

@testable import KageMobileKit

/// Allow Once is as strict on a phone on its side as upright, and nothing takes a tap where the keys just stood.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ChatSideCardsAllowTests {
  private typealias Typed = FieldOnACard

  /// A card whose tap may still count has no field to type in.
  private nonisolated static let withAField = TimedButton.allCases
    .filter { ![.sendAgain, .sendApprovalAgain].contains($0) }

  /// With a hardware keyboard the card has room for its buttons while its field has the focus.
  @Test(.timeLimit(.minutes(2)), arguments: withAField)
  func theMessageBoxGoingAndComingBackStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    try await card.onItsSide {
      let field = try await card.ownWords()
      if button != .sendBack { try await card.readsDown() }
      await card.settles()
      try #require(await card.app.window.becomes(within: 3) { card.isOn(button.label) }, "\(card.allowPlaces)")
      var keyboard: ScreenKeyboard?
      try await card.startsItsTimeAnew(button, "the box goes") {
        keyboard = try await card.takesTheKeyboard(field, .away)
        try #require(await card.app.window.becomes(within: 3) { card.reader.element("Message") == nil })
      }
      try await card.startsItsTimeAnew(button, "the box comes back") {
        field.resignFirstResponder()
        try #require(await card.app.window.becomes(within: 3) { card.reader.element("Message") != nil })
        await card.rests()
        if try !card.isBetweenTheBars(button.label) { try card.scrollToTheEnd() }
      }
      #expect(keyboard?.isUp == false)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func theCardKeepsItsLineAndNothingPassedOverCountsWhenTheBoxGoesAndComes(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    try await card.onItsSide {
      let field = try await card.ownWords()
      try card.scroll(toPart: 0.4)
      await card.rests()
      var keyboard: ScreenKeyboard?
      try await card.keepsItsLine("the box went and came back") {
        keyboard = try await card.takesTheKeyboard(field, .onTheScreen)
        #expect(card.reader.element("Message") == nil, "the message box is there")
        field.resignFirstResponder()
        try #require(await card.app.window.becomes(within: 3) { card.reader.element("Message") != nil })
      }
      #expect(keyboard?.isUp == false && card.lines?.isAllShown == false, "lines count as shown that nobody saw")
    }
  }

  /// The card follows the typed line past lines the person had jumped over, and says what was not on the screen yet.
  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func linesJumpedOverStayUnshownWhenTheCardFollowsTheTypedLine(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let unshown = ChatAllowWords.unshown
    try card.scrollToTheEnd()
    await card.rests()
    let field = try #require(card.fields.last)
    let keyboard = try await card.takesTheKeyboard(field, .onTheScreen)
    defer { withExtendedLifetime(keyboard) {} }
    field.insertText(Typed.sentence)
    await card.rests()
    try await card.onItsSide {
      await card.rests()
      #expect(card.showsTheTypedLine(of: field), "the typed line is out of sight: \(card.places)")
      field.selectAll(nil)
      field.deleteBackward()
      await card.rests()
      try card.scrollToTheEnd()
      await card.rests()
      await card.settlesAgain()
      #expect(card.lines?.isAllShown == false && !card.isOn("Allow Once"), "it can be allowed: \(card.allowPlaces)")
      let words = try #require(card.frame(unshown), "\(card.reader.labels.suffix(6))")
      #expect(try words.maxY <= card.seen().maxY + 1 && words.minY >= card.seen().minY - 1, "\(words), \(card.places)")
      #expect(card.reader.element("Allow Once")?.accessibilityHint == unshown)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [FieldCard.command, .change])
  func allowOnceIsOffWhileWordsForARefusalStandInTheField(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind, .away)
      try card.scrollToTheEnd()
      await card.rests()
      await card.settlesAgain()
      try #require(await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }, "\(typed.places)")
      try await typed.write(Typed.sentence)
      await card.settlesAgain()
      #expect(!card.isOn("Allow Once"), "Allow Once is on beside words for a refusal")
      #expect(card.isOn("Don't Allow"))
      card.app.send(.projects(.chatAnswer(.refusalWordsChanged(""))))
      await card.rests()
      await Self.comesOnAfter700Milliseconds(card, "the words are gone")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [FieldCard.command, .change])
  func allowOnceIsOffWhileHalfOfItIsOutOfSight(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind, .extraExtraExtraLarge)
    try await card.onItsSide {
      try await card.readsDown()
      await card.settlesAgain()
      try #require(await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }, "\(card.allowPlaces)")
      let place = try #require(card.frame("Allow Once"))
      let end = try card.seen().maxY
      try card.scroll(by: place.midY - end)
      await card.rests()
      await card.settlesAgain()
      #expect(!card.isOn("Allow Once"), "half of it is in sight: \(card.allowPlaces)")
      try card.scrollToTheEnd()
      await card.rests()
      await Self.comesOnAfter700Milliseconds(card, "it is whole again")
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: [false, true])
  func allowOnceIsOffUntilEveryLineWasShownAndTheCardSaysSo(_ isChange: Bool) async throws {
    let card = try await ShownCard.showing(LongCard.shorter(20, isChange: isChange), of: 20)
    try await card.onItsSide {
      try card.scrollToTheEnd()
      await card.rests()
      await card.settlesAgain()
      #expect(!card.isOn("Allow Once"), "lines weren't shown: \(card.allowPlaces)")
      #expect(card.reader.element(ChatAllowWords.unshown) != nil, "\(card.reader.labels.suffix(8))")
      try await card.readsDown()
      await card.settlesAgain()
      #expect(await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }, "\(card.allowPlaces)")
    }
  }

  private static func comesOnAfter700Milliseconds(_ card: ShownCard, _ name: String) async {
    #expect(!card.isOn("Allow Once"), "\(name): on at once")
    await card.app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await card.passes()
    #expect(!card.isOn("Allow Once"), "\(name): on after 699 ms")
    await card.app.clock.advance(by: .milliseconds(1))
    #expect(await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }, "\(name): \(card.allowPlaces)")
  }
}

/// What takes the keyboard from a card's field without the person.
nonisolated enum KeyboardTakenAway: CaseIterable {
  /// Somebody answered at the Mac.
  case closedAtTheMac
  /// The words are on their way, so the field takes no more of them.
  case sent
}

/// A finger that is typing comes down where the keys stood.
extension ChatSideCardsAllowTests {
  @Test(.timeLimit(.minutes(2)), arguments: FieldCard.lastFields, KeyboardTakenAway.allCases)
  func whereTheKeysStoodNothingTakesATapForAMoment(_ kind: FieldCard, _ taken: KeyboardTakenAway) async throws {
    let card = try await FieldOnACard.shown(kind)
    let draft = "Yes, do it"
    try await card.chat.write(draft)
    try await card.onItsSide {
      let typed = try await FieldOnACard.typing(on: card, kind)
      try await typed.write(FieldOnACard.sentence)
      if kind == .lastOfThree {
        for index in 0...1 {
          card.app.send(.projects(.chatAnswer(.ownWordsChanged(question: index, FieldOnACard.sentence))))
        }
      }
      await card.settlesAgain()
      if taken == .closedAtTheMac {
        card.app.mac.list(ClaudeRequestList(requests: []))
      } else {
        card.app.send(.projects(.chatAnswer(kind.isDecided || kind == .plan ? .denyTapped : .sendTapped)))
      }
      try #require(await card.app.window.becomes(within: 3) { !typed.field.isFirstResponder }, "\(typed.places)")
      try #require(await card.app.window.becomes(within: 3) { card.reader.element("Send") != nil })
      await card.passes()
      let wanted = ["Send"] + (taken == .closedAtTheMac ? ["Done"] : [])
      for button in wanted { #expect(!card.isOn(button), "\(button) takes a tap at once: \(typed.places)") }
      await card.app.clock.advance(by: .milliseconds(699))
      await card.passes()
      for button in wanted { #expect(!card.isOn(button), "\(button) takes a tap after 699 ms") }
      #expect(card.app.typing.said.isEmpty && card.app.state.projects.drafts.values.first == draft)
      await card.app.clock.advance(by: .milliseconds(1))
      for button in wanted {
        #expect(await card.app.window.becomes(within: 3) { card.isOn(button) }, "\(button) stays off after 700 ms")
      }
    }
  }
}
