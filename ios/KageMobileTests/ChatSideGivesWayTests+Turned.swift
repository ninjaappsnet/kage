import Testing
import UIKit

@testable import KageMobileKit

/// A reason is judged once, when it comes. What changes afterwards may take it out of sight, never the keyboard.
extension ChatSideGivesWayTests {
  private nonisolated static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [UIContentSizeCategory.large, largest])
  func aPhoneTurnedWithAReasonKeepsItsKeyboard(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.chat(saying: .nothing, size)
    let written = WrittenIn(
      window: card.app.window, box: try await card.chat.box(), page: card.app.window.window,
      keyboard: try ScreenKeyboard())
    try await written.takesTheKeyboard()
    await written.write("Shorter, please")
    try await written.comesBack(card)
    let isThere = await written.window.becomes(within: 3) { written.says(Reason.beginning) != nil }
    #expect(isThere, "upright: \(written.places)")
    #expect(written.keyboard.isUp, "upright the keyboard goes")
    try await card.onItsSide {
      try await written.expectsTheKeyboardToStay(whateverBecomesOf: Reason.beginning)
      if size == Self.largest || written.isOnTheLowestPhone {
        #expect(written.says(Reason.beginning) == nil, "it fits: \(written.places)")
      }
      try await written.putsTheKeyboardAway()
      #expect(try await written.isBack(Reason.beginning), "\(written.places)")
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [UIContentSizeCategory.extraExtraExtraLarge, largest])
  func largerTextWithAReasonKeepsTheKeyboard(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      try await written.comesBack(card)
      await written.rests()
      if !written.keyboard.isUp {
        await card.app.clock.advance(by: .milliseconds(700))
        try await written.takesTheKeyboard()
      }
      card.use(size)
      try await written.expectsTheKeyboardToStay(whateverBecomesOf: Reason.beginning)
      #expect(written.says(Reason.beginning) == nil, "it fits: \(written.places)")
      try await written.putsTheKeyboardAway()
      _ = await card.app.window.becomes(within: 3) { written.says(Reason.beginning) != nil }
      #expect(written.says(Reason.beginning) != nil, "\(written.places)")
    }
  }
}

extension WrittenIn {
  fileprivate var isOnTheLowestPhone: Bool { window.window.bounds.width < 850 }

  /// The reason stands whole, or it is away and Send's hint says it.
  fileprivate func expectsTheKeyboardToStay(whateverBecomesOf reason: String) async throws {
    await rests()
    let goes = await window.becomes(within: 2) { !box.isFirstResponder || !keyboard.isUp }
    #expect(!goes, "the keyboard goes: \(places)")
    if let shown = says(reason) {
      #expect(try isWhole(shown), "it is cut: \(places)")
    } else {
      #expect(await hint(names: reason), "\(element("Send")?.accessibilityHint ?? "none")")
    }
  }
}
