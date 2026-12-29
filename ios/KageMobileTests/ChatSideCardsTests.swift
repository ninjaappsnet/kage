import Testing
import UIKit

@testable import KageMobileKit

/// Whoever types on a card with the phone on its side sees the line being typed and the button that sends it.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ChatSideCardsTests {
  private typealias Typed = FieldOnACard

  private nonisolated static let sizes: [UIContentSizeCategory] = [
    .large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
  ]

  @Test(.timeLimit(.minutes(4)), arguments: FieldCard.allCases, sizes)
  func theTypedLineAndItsButtonStandWholeOverTheKeyboard(
    _ kind: FieldCard, _ size: UIContentSizeCategory
  ) async throws {
    for said in [SaidAboveTheBox.nothing, .stopped] {
      let card = try await Typed.shown(kind, size, saying: said)
      try await card.onItsSide {
        let typed = try await Typed.typing(on: card, kind)
        for words in ["", Typed.sentence, String(Typed.longest)] {
          try await typed.write(words)
          let name = "\(said), \(words.count) letters"
          #expect(typed.isTypedLineWhole, "\(name): the line is cut: \(typed.places)")
          if kind != .firstOfThree {
            #expect(typed.isWhole(typed.button), "\(name): the button is cut: \(typed.places)")
            let (button, field) = (card.frame(typed.button), typed.field.frameInWindow)
            #expect(button.map { $0.minX >= field.maxX } == true, "\(name): it isn't beside the field: \(typed.places)")
          }
          #expect(!typed.isThere("Message"), "\(name): the message box is there")
          if let status = said.beginning { #expect(!typed.isThere(status), "\(name): the status line is there") }
          #expect(typed.field.isFirstResponder && typed.keyboard.isUp, "\(name): the keyboard went")
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: FieldCard.allCases)
  func wordsCursorAndKeyboardStayThroughATurnBothWays(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind)
    let typed = try await Typed.typing(on: card, kind)
    try await typed.write(Typed.sentence)
    let place = try #require(typed.field.position(from: typed.field.beginningOfDocument, offset: 5))
    typed.field.selectedTextRange = typed.field.textRange(from: place, to: place)
    let stays = { (name: String) in
      let cursor = typed.field.selectedTextRange.map {
        typed.field.offset(from: typed.field.beginningOfDocument, to: $0.start)
      }
      #expect(typed.field.window != nil && typed.field.isFirstResponder, "\(name): the field lost the keyboard")
      #expect(cursor == 5, "\(name): the cursor is at \(cursor ?? -1)")
      #expect(typed.said == Typed.sentence, "\(name)")
    }
    try await card.onItsSide {
      await card.rests()
      stays("on its side")
      #expect(typed.isTypedLineWhole, "\(typed.places)")
    }
    await card.rests()
    stays("upright")
  }

  /// The place depends on how the phone is held, never on the keyboard.
  @Test(.timeLimit(.minutes(2)), arguments: [FieldCard.command, .change])
  func allowOnceStandsInARowOfItsOwnBelowTheFieldsRowOnlyOnItsSide(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind)
    let isBeside = {
      card.frame("Don't Allow").flatMap { deny in card.frame("Allow Once").map { abs($0.minY - deny.minY) < 1 } }
    }
    #expect(isBeside() == true, "upright: \(card.allowPlaces)")
    try await card.onItsSide {
      try card.scrollToTheEnd()
      await card.rests()
      let field = try await card.ownWords()
      for hasKeyboard in [false, true] {
        let keyboard = hasKeyboard ? try await card.takesTheKeyboard(field, .onTheScreen) : nil
        let (deny, allow) = (try #require(card.frame("Don't Allow")), try #require(card.frame("Allow Once")))
        #expect(deny.minX >= field.frameInWindow.maxX, "keyboard \(keyboard != nil): \(card.allowPlaces)")
        #expect(allow.minY >= max(deny.maxY, field.frameInWindow.maxY), "\(card.allowPlaces)")
      }
    }
    #expect(await card.app.window.becomes { isBeside() == true }, "upright again: \(card.allowPlaces)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: FieldCard.allCases)
  func withAHardwareKeyboardTheBoxAndTheStatusAreAwayWhileTheFieldHasTheFocus(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind, saying: .stopped)
    let status = try #require(SaidAboveTheBox.stopped.beginning)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind, .away)
      let isAway = await card.app.window.becomes(within: 3) { !typed.isThere("Message") && !typed.isThere(status) }
      #expect(isAway, "\(card.reader.labels.suffix(8))")
      typed.field.resignFirstResponder()
      let isBack = await card.app.window.becomes(within: 3) { typed.isThere("Message") && typed.isThere(status) }
      #expect(isBack, "\(card.reader.labels.suffix(8))")
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: FieldCard.lastFields, WayBack.allCases)
  func theMessageBoxComesBackWithItsDraftAndItsNotice(_ kind: FieldCard, _ way: WayBack) async throws {
    let (draft, reason) = ("Yes, do it", "Not sent: Claude is waiting")
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.isRefused(draft)
    try await card.list([kind.request])
    let box = try await card.chat.box()
    let parts = { card.reader.labels.filter { $0 == "Message" || $0.hasPrefix(reason) }.count }
    try await card.turn(to: .landscapeRight)
    do {
      let typed = try await Typed.typing(on: card, kind)
      #expect(await card.app.window.becomes(within: 3) { parts() == 0 }, "\(card.reader.labels.suffix(8))")
      #expect(box.window != nil, "what covers the chat goes unnoticed")
      try KeyPresses.press(.letterV, in: card.app.window.window)
      #expect(await card.app.window.becomes(within: 3) { typed.said == "V" }, "the card holds \(typed.said)")
      #expect(!box.isFirstResponder && box.text == draft, "the message box took a key: \(box.text ?? "")")
      switch way {
      case .keyboardGone: typed.field.resignFirstResponder()
      case .cardClosed: card.app.mac.list(ClaudeRequestList(requests: []))
      case .upright: try await card.turn(to: .portrait)
      }
      #expect(await card.app.window.becomes(within: 3) { parts() == 2 }, "\(card.reader.labels.suffix(8))")
      #expect(box.text == draft && card.app.state.projects.drafts.values.first == draft)
    } catch {
      try await card.turn(to: .portrait)
      throw error
    }
    try await card.turn(to: .portrait)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [FieldCard.question, .command, .change], sizes)
  func theFieldAndItsButtonStayInSightWhenTheKeyboardGoes(
    _ kind: FieldCard, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await Typed.shown(kind, size, saying: size.isAccessibilityCategory ? .nothing : .stopped)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind)
      try await typed.write(Typed.sentence)
      typed.field.resignFirstResponder()
      let isGone = await card.app.window.becomes(within: 3) { !typed.keyboard.isUp && typed.isThere("Message") }
      try #require(isGone, "\(typed.places)")
      await card.rests()
      let (field, room) = (typed.field.frameInWindow, try card.seen())
      #expect(field.minY >= room.minY - 1 && field.maxY <= room.maxY + 1, "the field is cut: \(typed.places)")
      #expect(typed.isWhole(typed.button), "the button is cut: \(typed.places)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aCardScrolledAfterTheKeyboardWentStaysThereWhenItIsLaidOutAnew() async throws {
    let card = try await Typed.shown(.change)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, .change)
      typed.field.resignFirstResponder()
      try #require(await card.app.window.becomes(within: 3) { !typed.keyboard.isUp && typed.isThere("Message") })
      await card.rests()
      let below = try card.offset()
      try card.scroll(toPart: 0)
      await card.rests()
      let top = try card.offset()
      try #require(below > top + 5, "the card has nothing to scroll: \(typed.places)")
      card.use(.extraLarge)
      await card.rests()
      let after = try card.offset()
      #expect(abs(after - top) < 1, "the card went from \(top) to \(after)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: FieldCard.allCases)
  func returnAddsALineAndSendsNothing(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind)
      try await typed.write("one")
      await card.settlesAgain()
      try typed.tapsReturn()
      let hasALine = await card.app.window.becomes(within: 3) { typed.said == "one\n" }
      #expect(hasALine, "the card holds \(typed.said)")
      let isWhole = typed.isTypedLineWhole
      #expect(isWhole, "\(typed.places)")
      try KeyPresses.press(.enter, in: card.app.window.window)
      let isSent = await card.app.window.becomes(within: 1) {
        card.app.typing.runsInFlight > 0 || !card.app.state.projects.chatAnswer.taps.isEmpty
      }
      #expect(!isSent, "Return sent the words")
    }
  }

  /// A 13 mini leaves 66 points, an iPhone 17 a hundred.
  @Test(.timeLimit(.minutes(2)), arguments: FieldCard.allCases)
  func onlyThePhoneWithTheLowestRoomDrawsTheLargestTextsSmaller(_ kind: FieldCard) async throws {
    let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    let card = try await Typed.shown(kind, largest)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind)
      let wanted: [CGFloat: UIContentSizeCategory] = [812: .accessibilityExtraLarge, 874: largest]
      let size = try #require(wanted[card.app.window.window.bounds.width], "no other phone was measured")
      let font = UIFont.preferredFont(
        forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
      let line = try #require(typed.field.font?.lineHeight)
      #expect(abs(line - font.lineHeight) < 0.5, "a line is \(line) high, not \(font.lineHeight)")
    }
  }
}

nonisolated enum WayBack: CaseIterable {
  case keyboardGone
  case cardClosed
  case upright
}

extension ShownCard {
  /// The message comes back to its box, with the reason above it.
  func isRefused(_ draft: String) async throws {
    try await chat.write(draft)
    try await chat.tap("Send")
    try #require(await chat.goesOut())
    try chat.answer(.notTyped(.waiting))
    try #require(await reader.finds { $0.hasPrefix("Not sent") } != nil, "\(reader.labels.suffix(8))")
    let box = try await chat.box()
    try #require(await app.window.becomes { box.text == draft })
  }
}
