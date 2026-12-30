import Testing
import UIKit

@testable import KageMobileKit

/// What gives way above the message box, or comes back, changes the room of a live card: its times start anew.
@MainActor
@Suite(.serialized)
struct ChatSideCardRoomTests {
  /// No time passes for the app but what the test lets pass.
  private static func isOffFor700Milliseconds(_ card: ShownCard, _ name: String) async {
    #expect(!card.isOn("Allow Once"), "\(name): Allow Once is on at once")
    await card.app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await card.passes()
    #expect(!card.isOn("Allow Once"), "\(name): Allow Once is on after 699 ms")
    #expect(card.app.typing.said.isEmpty, "\(name): something was sent")
    await card.app.clock.advance(by: .milliseconds(1))
    let isOn = await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }
    #expect(isOn, "\(name): Allow Once is off after 700 ms: \(card.places)")
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func theKeyboardComingAndGoingStartsTheTimesAnew() async throws {
    let card = try await ShownCard.chat(saying: .working)
    try await card.list([AllowSamples.request(1)])
    try #require(await card.reader.finds("Allow Once") != nil)
    try await card.writesOnItsSide { written in
      try await written.putsTheKeyboardAway()
      try await card.readsDown()
      await card.rests()
      await card.settlesAgain()
      try #require(await card.app.window.becomes { card.isOn("Allow Once") }, "\(card.places)")
      try await written.takesTheKeyboard()
      #expect(!card.isOn("Allow Once"), "Allow Once stays on over the keyboard")
      await card.settlesAgain()
      try await written.putsTheKeyboardAway()
      await card.rests()
      try card.scrollToTheEnd()
      await card.rests()
      await Self.isOffFor700Milliseconds(card, "the keyboard went")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aLineMoreInTheBoxStartsTheTimesAnew() async throws {
    let card = try await ShownCard.chat(saying: .working)
    try await card.list([AllowSamples.request(1)])
    let box = try await card.chat.box()
    let written = WrittenIn(
      window: card.app.window, box: box, page: card.app.window.window, keyboard: try ScreenKeyboard())
    try await written.takesTheKeyboard()
    try await card.readsDown()
    await card.settlesAgain()
    try #require(await card.app.window.becomes { card.isOn("Allow Once") }, "\(card.places)")
    await written.write("one\ntwo")
    await card.rests()
    await Self.isOffFor700Milliseconds(card, "a line more")
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [LongCard.command, .change])
  func theFirstLineInSightStaysThroughIt(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let box = try await card.chat.box()
    try await card.onItsSide {
      let written = WrittenIn(
        window: card.app.window, box: box, page: card.app.window.window, keyboard: try ScreenKeyboard())
      try card.scroll(toPart: 0.4)
      await card.rests()
      let isAllShown = card.lines?.isAllShown
      try await card.keepsItsLine("the keyboard came and went") {
        try await written.takesTheKeyboard()
        try await written.putsTheKeyboardAway()
      }
      #expect(isAllShown == false && card.lines?.isAllShown == false, "lines count as shown that nobody saw")
    }
  }

  /// On the lowest phone the card has no room beside the box, so it comes into sight when the app puts the keyboard
  /// away, with Allow Once where the keys stood.
  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func aCardThatComesIntoSightWhereTheKeysStoodTakesNoTapForAMoment() async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.list([AllowSamples.request(1)])
    try #require(await card.reader.finds("Allow Once") != nil)
    try await card.readsDown()
    try await card.writesOnItsSide { written in
      let isASmallPhone = card.app.window.window.bounds.width < 850
      await written.write("Shorter, please")
      await card.settlesAgain()
      if isASmallPhone {
        #expect(await card.app.window.becomes(within: 3) { card.allowing?.view == nil }, "\(card.places)")
      }
      try #require(written.element("Send")?.accessibilityActivate() == true)
      try #require(await card.chat.goesOut())
      let said = card.app.typing.said.count
      try card.chat.answer(.notTyped(.waiting))
      let goes = await written.seesTheKeyboardGo()
      if isASmallPhone { #expect(goes, "the keyboard stays: \(written.places)") }
      guard goes else { return }
      await card.rests()
      try card.scrollToTheEnd()
      await card.rests()
      try #require(await card.app.window.becomes { card.allowing?.view != nil }, "\(card.places)")
      #expect(!card.isOn("Allow Once"), "Allow Once is on at once")
      await card.app.clock.advance(by: .milliseconds(699))
      await card.passes()
      #expect(!card.isOn("Allow Once"), "Allow Once is on after 699 ms")
      #expect(card.app.typing.said.count == said)
      await card.app.clock.advance(by: .milliseconds(1))
      #expect(await card.app.window.becomes(within: 3) { card.isOn("Allow Once") }, "\(card.places)")
    }
  }
}
