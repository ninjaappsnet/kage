import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// A file change that gets no card because of its size: the chat says so and offers the terminal.
@MainActor
@Suite(.serialized)
struct ChatTooLongTests {
  private static let sentence =
    "This change is too long to show here. Kage's Settings on the Mac name the limits."
  private static let title = "Claude asks for permission in the terminal."
  private static let claudes = "approve Write: a.txt"
  private static let withTheWord =
    #"{"requests":[],"waiting":{"kind":"permission","words":"approve Write: a.txt","reason":"changeTooLong"}}"#

  private static func shown(_ line: String) async throws -> ShownCard {
    let card = try await ShownCard()
    let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
    try await card.list(list.requests, waiting: list.waiting)
    #expect(await card.shows(claudes), "\(card.reader.labels)")
    return card
  }

  @Test(.timeLimit(.minutes(1))) func theChatSaysThatTheChangeIsTooLongAndOffersTheTerminal() async throws {
    let card = try await Self.shown(Self.withTheWord)
    #expect(card.reader.element(Self.sentence) != nil, "\(card.reader.labels)")
    #expect(card.reader.element(Self.title) != nil, "\(card.reader.labels)")
    for button in ["Allow Once", "Don't Allow", "Send to Claude"] {
      #expect(card.reader.element(button) == nil, "\(button) stands there")
    }
    let terminal = try #require(card.reader.all("Open Terminal").last, "\(card.reader.labels)")
    #expect(terminal.accessibilityActivate())
    #expect(await card.app.window.becomes { card.app.connection?.face == .terminal })
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["", #","reason":"commandTooLong""#, #","reason":7"#, #","reason":null"#])
  func withoutAWordTheAppKnowsItSaysWhatItSaid(_ reason: String) async throws {
    let card = try await Self.shown(Self.withTheWord.replacing(#","reason":"changeTooLong""#, with: reason))
    #expect(card.reader.element(Self.title) != nil, "\(card.reader.labels)")
    #expect(!card.reader.labels.contains { $0.contains("too long") }, "\(card.reader.labels)")
  }

  private static func fillsTheScreen(
    _ text: UIContentSizeCategory, _ hasReason: Bool, isTyping: Bool = false
  ) async throws -> ShownCard {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    if isTyping { try card.isOverAKeyboard() }
    let line = hasReason ? withTheWord : withTheWord.replacing(#","reason":"changeTooLong""#, with: "")
    let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
    try await card.list(list.requests, waiting: list.waiting)
    #expect(await card.shows(title), "\(card.reader.labels)")
    return card
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge], [false, true])
  func openTerminalIsInSightHoweverLargeTheText(_ text: UIContentSizeCategory, _ isTyping: Bool) async throws {
    for hasReason in [true, false] {
      let card = try await Self.fillsTheScreen(text, hasReason, isTyping: isTyping)
      let isInSight = await card.app.window.becomes { (try? card.isBetweenTheBars("Open Terminal")) == true }
      #expect(isInSight, "with a reason: \(hasReason), \(card.places)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func wordsTallerThanTheirRoomBeginInSightAndFlashTheirScrollIndicator(_ hasReason: Bool) async throws {
    for (text, isTall) in [(UIContentSizeCategory.large, false), (.accessibilityExtraExtraExtraLarge, true)] {
      let card = try await Self.fillsTheScreen(text, hasReason)
      let hasFlashed = await card.app.window.becomes(within: 2) { (try? card.indicatorIsShown()) == true }
      #expect(hasFlashed == isTall, "at \(text.rawValue)")
      let (bar, title) = (try card.barBottom(), try #require(card.frame(Self.title)))
      let terminal = try #require(card.frame("Open Terminal"))
      #expect(title.minY >= bar && title.maxY <= terminal.minY, "\(card.places)")
    }
  }

  @Test(.timeLimit(.minutes(1))) func theNextPromptFlashesTheScrollIndicatorToo() async throws {
    let card = try await Self.fillsTheScreen(.accessibilityExtraExtraExtraLarge, true)
    try #require(await card.app.window.becomes(within: 2) { (try? card.indicatorIsShown()) == true })
    try #require(await card.app.window.becomes(within: 5) { (try? card.indicatorIsShown()) == false })
    try await card.list(
      [], waiting: ClaudeWaiting(kind: .permission, words: "approve Write: b.txt", reason: .changeTooLong))
    #expect(await card.app.window.becomes(within: 2) { (try? card.indicatorIsShown()) == true })
  }

  @Test(.timeLimit(.minutes(1))) func theSentenceGoesWithItsPrompt() async throws {
    let card = try await Self.shown(Self.withTheWord)
    try #require(card.reader.element(Self.sentence) != nil, "\(card.reader.labels)")
    try await card.list([], waiting: ClaudeWaiting(kind: .permission, words: "approve Write: b.txt"))
    #expect(await card.shows("approve Write: b.txt"))
    #expect(card.reader.element(Self.sentence) == nil, "\(card.reader.labels)")
    try await card.list([])
    #expect(await card.app.window.becomes { card.reader.element("Claude's words, shortened") == nil })
  }
}
