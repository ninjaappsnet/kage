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

  nonisolated enum Ending: String, CaseIterable {
    case unknown = "It isn't known whether the answer arrived."
    case notSent = "Claude no longer asks this."
  }

  /// A sentence that ends at the foot's edge would pass for all of them.
  @Test(
    .timeLimit(.minutes(3)), arguments: [FieldCard.question, .command, .change], Ending.allCases)
  func wordsThatGoOnOutOfSightHaveAMark(_ kind: FieldCard, _ ending: Ending) async throws {
    let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    let card = try await FieldOnACard.shown(kind, saying: .working)
    if kind == .question { try await card.pick("Red") }
    if ending == .unknown {
      await card.settlesAgain()
      try await card.chat.tap(kind == .question ? "Send to Claude" : "Don't Allow")
      try #require(await card.chat.goesOut())
      card.app.typing.answerRun(.failure(KageSSHError.closed))
      try #require(await card.reader.finds { $0.contains(ending.rawValue) } != nil, "\(card.reader.labels.suffix(10))")
    }
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(10))")
    let foot = WrittenIn(
      window: card.app.window, box: try await card.chat.box(), page: card.app.window.window,
      keyboard: try ScreenKeyboard())
    let expectsAMark = { (name: String) async throws in
      await card.rests()
      let words = try #require(foot.element { $0.contains(ending.rawValue) }, "\(card.reader.labels.suffix(10))")
      foot.expectsAMarkOnlyOverSomething(around: words, "\(kind), \(ending), \(name)")
      return try foot.isWhole(words)
    }
    #expect(try await expectsAMark("upright"))
    card.use(largest)
    _ = try await expectsAMark("upright, the largest text")
    try await card.onItsSide {
      let isWhole = try await expectsAMark("on its side, the largest text")
      let hasRoomForTwoLines = card.app.window.window.bounds.width >= 874
      #expect(isWhole || ending == .unknown || !hasRoomForTwoLines, "\(card.places)")
      card.use(.large)
      #expect(try await expectsAMark("on its side"))
    }
  }
}
