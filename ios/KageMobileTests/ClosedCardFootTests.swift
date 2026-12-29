import Testing
import UIKit

@testable import KageMobileKit

/// What a closed card says became of the tap on it, on a phone on its side with a status line under it.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ClosedCardFootTests {
  @Test(
    .timeLimit(.minutes(2)), arguments: [FieldCard.question, .command, .change],
    [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
  func onItsSideAWholeLineOfWhatBecameOfTheTapCanBeRead(_ kind: FieldCard, _ size: UIContentSizeCategory) async throws {
    let card = try await FieldOnACard.shown(kind, size, saying: .working)
    if kind == .question { try await card.pick("Red") }
    await card.settlesAgain()
    try await card.chat.tap(kind == .question ? "Send to Claude" : "Don't Allow")
    try #require(await card.chat.goesOut())
    card.app.typing.answerRun(.failure(KageSSHError.closed))
    try #require(await card.reader.finds { $0.hasPrefix("It isn't known") } != nil, "\(card.reader.labels.suffix(10))")
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(10))")
    try await card.onItsSide {
      await card.rests()
      try #require(card.reader.labels.contains { $0.hasSuffix("Claude is working…") }, "\(card.reader.labels)")
      let words = try #require(await card.reader.finds { $0.hasPrefix("It isn't known") })
      let seen = words.scrollViewsAround.reduce(words.accessibilityFrame) { $0.intersection($1.shown) }
      let traits = UITraitCollection(preferredContentSizeCategory: size)
      let line = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).lineHeight
      let measured = "\(seen.height) of \(words.accessibilityFrame.height) in sight, a line is \(line)"
      print("FOOT \(kind) \(size.rawValue): \(measured), Done \(card.frame("Done") ?? .null)")
      #expect(seen.height >= line - 0.5, "\(measured): \(card.places)")
      #expect(try card.isBetweenTheBars("Done"), "\(card.places)")
    }
  }
}
