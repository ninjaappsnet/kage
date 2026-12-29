import Testing
import UIKit

@testable import KageMobileKit

/// A long draft in the message box leaves a card of Claude's its room while a phone is on its side.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ChatSideDraftTests {
  private static let draft = String(repeating: "Please read this. ", count: 27)

  @Test(
    .timeLimit(.minutes(2)), arguments: [FieldCard.question, .command, .plan],
    [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
  func besideALiveCardTheMessageBoxHasOneLineUntilItHasTheKeyboard(
    _ kind: FieldCard, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await FieldOnACard.shown(kind, size)
    let box = try await card.chat.box()
    try await card.onItsSide {
      await card.rests()
      let (line, room) = (box.frameInWindow.height, try card.seen().height)
      let keyboard = try await card.takesTheKeyboard(box, .away)
      defer { withExtendedLifetime(keyboard) {} }
      box.insertText(Self.draft)
      let isWritten = await card.app.window.becomes { card.app.state.projects.drafts.values.first == Self.draft }
      try #require(isWritten, "the box holds \(box.text.count) letters")
      await card.rests()
      let lines = box.frameInWindow.height
      #expect(lines > line * 1.4, "with the keyboard it is \(lines) high, a line \(line)")

      box.resignFirstResponder()
      let isOneLine = await card.app.window.becomes(within: 3) { box.frameInWindow.height <= line + 1 }
      await card.rests()
      #expect(isOneLine, "without the keyboard it is \(box.frameInWindow.height) high, a line \(line)")
      let left = try card.seen().height
      #expect(left >= room - 1, "the card had \(room), then \(left)")
      #expect(box.text == Self.draft)
      #expect(box.wrongWithItsLines == nil, "\(box.wrongWithItsLines ?? "")")

      card.app.mac.list(ClaudeRequestList(requests: []))
      let isBack = await card.app.window.becomes(within: 3) { box.frameInWindow.height >= lines - 1 }
      #expect(isBack, "beside a closed card it is \(box.frameInWindow.height) high, it was \(lines)")
    }
  }
}
