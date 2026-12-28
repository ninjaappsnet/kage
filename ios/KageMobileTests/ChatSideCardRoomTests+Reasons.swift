import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension ChatSideCardRoomTests {
  /// Beside a card, with the keyboard away, the words scroll above their button. At least a line of them is in sight,
  /// and the card keeps the room in which it counts as seen.
  @Test(
    .timeLimit(.minutes(3)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: [FieldCard.command, .question])
  func whyAMessageCameBackCanBeReadBesideACardAtEveryTextSize(_ kind: FieldCard) async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.isRefused("Yes, do it")
    try await card.list([kind.request])
    try #require(await card.app.window.becomes { card.allowing?.view != nil }, "\(card.places)")
    let box = try await card.chat.box()
    box.resignFirstResponder()
    try await card.onItsSide {
      for size in DynamicTypeSize.allCases.map(UIContentSizeCategory.init) {
        card.use(size)
        await card.passes()
        await card.rests()
        let reason = try #require(
          AccessibilityClient.elements(in: card.app.window.window).first {
            $0.accessibilityLabel?.hasPrefix("Not sent") == true
          }, "\(size.rawValue)")
        let shown = reason.scrollViewsAround.reduce(reason.accessibilityFrame) { $0.intersection($1.shown) }
        let drawn = size > .accessibilityExtraLarge ? .accessibilityExtraLarge : size
        let line = UIFont.preferredFont(
          forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: drawn)
        ).lineHeight
        #expect(shown.height >= line - 1, "\(size.rawValue): \(shown.height) points of a reason in sight")
        let seen = try card.seen()
        #expect(seen.height >= 44, "\(size.rawValue): the card has \(seen.height) points")
        let send = try #require(card.frame("Send"))
        #expect(send.maxY <= card.app.window.window.bounds.height + 1, "\(size.rawValue): Send ends at \(send.maxY)")
      }
    }
  }
}
