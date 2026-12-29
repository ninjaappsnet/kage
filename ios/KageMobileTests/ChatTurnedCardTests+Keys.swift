import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// End and Page Down, and what is typed after a jump past lines.
extension ChatTurnedCardTests {
  @Test(
    .timeLimit(.minutes(2)), arguments: [LongCard.command, .change],
    [UIKeyboardHIDUsage.keyboardEnd, .keyboardPageDown])
  func aKeyTakesTheCardBackToTheFirstLineThatWasNotShownAndOnFromThere(
    _ kind: LongCard, _ key: UIKeyboardHIDUsage
  ) async throws {
    try await HardwareKeyboard.with(true) {
      let (card, looks) = try await ShownCard.watched(kind.request, of: LongCard.count)
      defer { looks.ends() }
      let keyboard = try await card.jumpsToItsFieldAtTheEnd(.away)
      defer { withExtendedLifetime(keyboard) {} }
      let unshown = try #require(looks.missing(of: LongCard.count).first)
      try await card.presses(key)
      let place = try #require(card.numberedLines().first { $0.line == unshown }).frame.minY - card.seen().minY
      #expect(place >= -1 && place <= 8, "line \(unshown) wasn't shown, it stands at \(place): \(looks.places)")
      #expect(!card.isOn("Allow Once"))
      try await card.goesOn(with: key, to: LongCard.count, looks)
      await card.settlesAgain()
      #expect(card.isOn("Allow Once"), "\(card.allowPlaces)")
    }
  }

  /// The system scrolls a scroll view by keys beside the app, and whoever is later wins.
  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allCases)
  func onlyTheAppScrollsACardByKeys(_ kind: LongCard) async throws {
    try await HardwareKeyboard.with(true) {
      let card = try await ShownCard.long(kind)
      #expect(try #require(card.scrolling).allowsKeyboardScrolling == false, "the system scrolls the new card by keys")
      if let field = card.fields.last {
        let keyboard = try await card.takesTheKeyboard(field, .away)
        defer { withExtendedLifetime(keyboard) {} }
        #expect(try #require(card.scrolling).allowsKeyboardScrolling == false, "it does once a field has the keyboard")
      }
      card.use(.accessibilityLarge)
      await card.rests()
      #expect(try #require(card.scrolling).allowsKeyboardScrolling == false, "it does once the card is laid out anew")
    }
  }

  /// With the field's edge in sight while the card was still on its way, the app went on to the line being typed.
  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: 34...49, [false, true])
  func onAPhoneOnItsSideEndPassesNoLineAndStandsStillNowhere(_ count: Int, _ hasWords: Bool) async throws {
    try await HardwareKeyboard.with(true) {
      let (card, looks) = try await ShownCard.watched(LongCard.shorter(count), of: count)
      defer { looks.ends() }
      let box = try await card.chat.box()
      looks.thePersonDoesSomething()
      try await card.onItsSide {
        await card.rests()
        looks.stays("the turn")
        let keyboard = try await card.takesTheKeyboard(box, .away)
        defer { withExtendedLifetime(keyboard) {} }
        looks.thePersonDoesSomething()
        try KeyPresses.press(.tab, holding: .shift, in: card.app.window.window)
        let field = try #require(card.fields.last)
        try #require(await card.app.window.becomes { field.isFirstResponder }, "the field has no keyboard")
        await card.rests()
        looks.stays("Shift-Tab")
        looks.thePersonDoesSomething()
        if hasWords { field.insertText(String(repeating: "between green and blue ", count: 8)) }
        await card.rests()
        looks.stays("the words")
        try await card.goesOn(with: .keyboardEnd, to: count, looks)
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func aRefusalTypedAfterAJumpStaysInSightAndGoesOut(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let keyboard = try await card.jumpsToItsFieldAtTheEnd(.onTheScreen)
    defer { withExtendedLifetime(keyboard) {} }
    let field = try #require(card.fields.last)
    let height = field.bounds.height
    for _ in 0..<20 where field.bounds.height <= height {
      field.insertText("between green and blue ")
      _ = await card.app.window.becomes(within: 0.3) { field.bounds.height > height }
      await card.rests()
      #expect(card.showsTheTypedLine(of: field), "the line being typed is out of sight: \(card.places)")
    }
    try #require(field.bounds.height > height, "the field stays one line high")
    let words = try #require(field.text)
    field.selectAll(nil)
    field.deleteBackward()
    await card.rests()
    await card.settlesAgain()
    #expect(!card.isOn("Allow Once"), "it can be allowed after a jump past its lines")
    field.insertText(words)
    await card.rests()
    #expect(card.showsTheTypedLine(of: field), "the line being typed is out of sight: \(card.places)")
    await card.settlesAgain()
    try await card.chat.tap("Don't Allow")
    try #require(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.decision) == [.deny(words: words)])
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func aLetterTypedAboveALineThatWasNotShownLeavesTheCardAtItsLine(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let keyboard = try await card.jumpsToItsFieldAtTheEnd(.onTheScreen)
    defer { withExtendedLifetime(keyboard) {} }
    let field = try #require(card.fields.last)
    field.insertText("No")
    await card.rests()
    try card.scroll(by: -card.seen().height * 3)
    await card.rests()
    try #require(!card.showsTheTypedLine(of: field))
    try await card.keepsItsLine("a letter") {
      field.insertText("a")
      _ = await card.app.window.becomes(within: 0.5) { false }
    }
    try await card.keepsItsLine("a line more") {
      field.insertText(String(repeating: " between green and blue", count: 4))
      _ = await card.app.window.becomes(within: 0.5) { false }
    }
  }

  /// The cursor has its new line at once, and the field its new height only with the next layout.
  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func aLookBeforeTheFieldIsLaidOutDoesNotLoseTheTypedLine(_ size: UIContentSizeCategory) async throws {
    let card = try await FieldOnACard.shown(.command, size)
    let typed = try await FieldOnACard.typing(on: card, .command)
    let lines = try #require(card.lines)
    for words in [String(FieldOnACard.longest.prefix(78)), FieldOnACard.sentence] {
      typed.field.selectAll(nil)
      typed.field.insertText(words)
      lines.look()
      try #require(await card.app.window.becomes { typed.said == words })
      await card.rests()
      #expect(typed.isTypedLineWhole, "\(words.count) letters: \(typed.places)")
    }
  }

  /// SwiftUI moves the frames of the lines a pass after the scroll, so the line is found at that place beforehand. The
  /// room a card has is worked out anew at every look, and its last digits differ.
  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allCases, [0, 0.005] as [CGFloat])
  func aCardScrolledAndLaidOutAnewInTheSamePassKeepsTheLineItWasScrolledTo(
    _ kind: LongCard, _ digits: CGFloat
  ) async throws {
    let card = try await ShownCard.long(kind)
    let window = card.app.window.window
    let whole = window.frame
    for (start, end) in [(0.1, 0.5), (0.8, 0.3)] as [(CGFloat, CGFloat)] {
      try card.scroll(toPart: end)
      await card.rests()
      let line = try card.linesInSight().first
      try card.scroll(toPart: start)
      await card.rests()
      try #require(card.scrolling).contentInset.bottom += digits
      try card.scroll(toPart: end)
      window.frame.size.width = (whole.width * 0.7).rounded()
      window.layoutIfNeeded()
      await card.rests()
      let after = try card.linesInSight().first
      #expect(after == line || after == line - 1, "from \(start) scrolled to line \(line), then \(after) is first")
      window.frame = whole
      await card.rests()
    }
  }
}

extension StandstillLooks {
  fileprivate func stays(_ step: String) {
    let moves = movesByItself()
    #expect(moves.isEmpty, "\(step): the card moved on by itself, \(moves)")
  }
}

extension ShownCard {
  fileprivate func jumpsToItsFieldAtTheEnd(_ place: KeyboardPlace) async throws -> ScreenKeyboard {
    try scrollToTheEnd()
    await rests()
    _ = await app.window.becomes(within: 0.4) { false }
    return try await takesTheKeyboard(#require(fields.last), place)
  }

  fileprivate func presses(_ key: UIKeyboardHIDUsage) async throws {
    let top = try offset()
    try KeyPresses.press(key, in: app.window.window)
    _ = await app.window.becomes(within: 1) { (try? offset()) != top }
    await rests()
  }

  /// To the card's end. Each press moves the card once, and none past a line that wasn't shown.
  fileprivate func goesOn(
    with key: UIKeyboardHIDUsage, to count: Int, _ looks: StandstillLooks
  ) async throws {
    var presses = 0
    while !isAtItsEnd, presses < 40 {
      presses += 1
      let top = try offset()
      looks.thePersonDoesSomething()
      try await self.presses(key)
      looks.stays("press \(presses)")
      let (first, missing) = (try linesInSight().first, looks.missing(of: count))
      #expect(missing.allSatisfy { $0 >= first }, "press \(presses) passed \(missing), \(looks.places)")
      let isMoved = try offset() > top
      #expect(isMoved, "press \(presses) doesn't move the card from \(top)")
      guard isMoved else { return }
    }
    let missing = looks.missing(of: count)
    #expect(isAtItsEnd && missing.isEmpty, "after \(presses) presses never shown: \(missing), \(looks.places)")
  }
}
