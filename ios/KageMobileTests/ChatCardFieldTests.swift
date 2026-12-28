import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// The words in a card's own field can always be read.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ChatCardFieldTests {
  private typealias Typed = FieldOnACard

  /// It isn't known whether a plan's words arrived, or a question's answer is on its way.
  @Test(
    .timeLimit(.minutes(3)), arguments: [FieldCard.plan, .question],
    [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func aFieldThatCantBeTypedInHoldsAllItsLines(_ kind: FieldCard, _ size: UIContentSizeCategory) async throws {
    let words = "Leave the second step out, and say why the first one is needed before you go on with the others."
    for isOnItsSide in [false, true] {
      let card = try await Typed.shown(kind, size)
      try await card.turn(to: isOnItsSide ? .landscapeRight : .portrait)
      do {
        var field = try await card.ownWords()
        if kind == .plan {
          card.app.send(.projects(.chatAnswer(.refusalWordsChanged(words))))
        } else {
          card.app.send(.projects(.chatAnswer(.ownWordsChanged(question: 0, words))))
        }
        try #require(await card.app.window.becomes { field.text == words })
        await card.settlesAgain()
        card.app.send(.projects(.chatAnswer(kind == .plan ? .denyTapped : .sendTapped)))
        try #require(await card.chat.goesOut())
        if kind == .plan {
          card.app.typing.answerRun(.failure(KageSSHError.closed))
          try #require(await card.reader.finds("Send Again") != nil, "\(card.reader.labels.suffix(8))")
        }
        await card.rests()
        field = try await card.ownWords()
        #expect(field.text == words, "the field holds \(field.text ?? "nothing")")
        let name = "on its side \(isOnItsSide)"
        #expect(!card.app.state.projects.chatAnswer.mayChoose, "\(name): the field takes words")
        let line = try #require(field.font?.lineHeight)
        #expect(
          field.bounds.height >= field.contentSize.height - line / 2,
          "\(name): \(field.contentSize.height) points of words in \(field.bounds.height)")
        #expect(try Self.canBeRead(field, in: card), "\(name): \(field.frameInWindow), \(card.places)")
      } catch {
        try await card.turn(to: .portrait)
        throw error
      }
      try await card.turn(to: .portrait)
    }
  }

  /// A finger brings the first and the last line into sight.
  private static func canBeRead(_ field: UITextView, in card: ShownCard) throws -> Bool {
    let scroll = try #require(field.scrollViewsAround.first, "nothing scrolls around the field")
    let line = try #require(field.font?.lineHeight)
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    let top = -scroll.adjustedContentInset.top
    return [CGFloat(0), field.bounds.height - line].allSatisfy { place in
      let away = field.convert(CGPoint(x: 0, y: place), to: nil).y - scroll.shown.minY
      scroll.contentOffset.y = min(max(scroll.contentOffset.y + away, top), max(end, top))
      let part = field.convert(CGRect(x: 0, y: place, width: 10, height: line), to: nil)
      return part.minY >= scroll.shown.minY - 1 && part.maxY <= scroll.shown.maxY + 1
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: FieldCard.lastFields)
  func afterAChangeOfTheTextSizeTheRowIsWholeWithoutAnotherLetter(_ kind: FieldCard) async throws {
    let card = try await Typed.shown(kind)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, kind)
      try await typed.write(Typed.sentence)
      let sizes = DynamicTypeSize.allCases.map(UIContentSizeCategory.init)
      for size in sizes + [.large, .accessibilityExtraExtraExtraLarge, .large] {
        card.use(size)
        await card.passes()
        await card.rests()
        let isWhole = await card.app.window.becomes(within: 3) {
          typed.isTypedLineWhole && typed.isWhole(typed.button)
        }
        #expect(isWhole, "\(size.rawValue): \(typed.places)")
        #expect(typed.field.isFirstResponder, "\(size.rawValue): the keyboard went")
      }
    }
  }
}
