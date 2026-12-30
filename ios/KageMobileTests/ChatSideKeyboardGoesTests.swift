import Testing
import UIKit

@testable import KageMobileKit

/// On its side the keyboard goes and the message box and the status line come back. What was typed on the card, and the
/// button that sends it, stay in sight.
@MainActor
@Suite(.serialized, .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone })
struct ChatSideKeyboardGoesTests {
  private typealias Typed = FieldOnACard

  @Test(.timeLimit(.minutes(2)), arguments: KeyboardGoes.rows)
  func theFieldAndItsButtonStayInSight(_ row: KeyboardGoes) async throws {
    let card = try await Typed.shown(row.kind, row.size, saying: row.said)
    try await HardwareKeyboard.with(false) {
      try await card.onItsSide {
        let typed = try await Typed.typing(on: card, row.kind)
        try await typed.write(Typed.sentence)
        try await row.way.puts(typed.keyboard, awayFrom: typed.field)
        let keepsTheFocus = row.way == .hardwareKeyboard
        let isGone = await card.app.window.becomes(within: 3) {
          !typed.keyboard.isUp && typed.isThere("Message") != keepsTheFocus
        }
        try #require(isGone, "\(typed.places)")
        await card.rests()
        #expect(typed.field.isFirstResponder == keepsTheFocus)
        if let status = row.said.beginning { #expect(typed.isThere(status) != keepsTheFocus) }
        #expect(typed.isThere("Message") != keepsTheFocus)
        #expect(typed.isFieldWhole, "the field is cut: \(typed.places)")
        if keepsTheFocus { #expect(typed.isTypedLineWhole, "the typed line is cut: \(typed.places)") }
        #expect(typed.isWhole(typed.button), "the button is cut: \(typed.places)")
      }
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aScrollByAFingerWhileTheKeyboardGoesIsNotTakenBack() async throws {
    let card = try await Typed.shown(.change)
    try await card.onItsSide {
      let typed = try await Typed.typing(on: card, .change)
      let below = try card.offset()
      typed.field.resignFirstResponder()
      try await card.withAFinger {
        try card.scroll(toPart: 0)
        await card.frames(3)
      }
      try #require(await card.app.window.becomes(within: 3) { !typed.keyboard.isUp && typed.isThere("Message") })
      await card.rests()
      let after = try card.offset()
      #expect(after < below - 5 && after <= 0, "the card went from \(below) to \(after)")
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
}

nonisolated struct KeyboardGoes: CustomTestStringConvertible {
  enum Way: CaseIterable {
    case focusGoes
    case keyThatHidesIt
    case hardwareKeyboard

    @MainActor
    func puts(_ keyboard: ScreenKeyboard, awayFrom field: UITextView) async throws {
      switch self {
      case .focusGoes: try #require(field.resignFirstResponder())
      case .keyThatHidesIt: try keyboard.hides()
      case .hardwareKeyboard: try await keyboard.givesWayToAHardwareKeyboard()
      }
    }
  }

  let kind: FieldCard
  let size: UIContentSizeCategory
  let said: SaidAboveTheBox
  let way: Way

  var testDescription: String { "\(kind), \(size.rawValue), \(said), \(way)" }

  /// Beside the status line the largest text leaves a card less room than its button needs.
  private static func saidAbove(_ size: UIContentSizeCategory) -> [SaidAboveTheBox] {
    size.isAccessibilityCategory ? [.nothing] : [.nothing, .stopped]
  }

  static let rows = [FieldCard.question, .command, .plan].flatMap { kind in
    [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge].flatMap { size in
      saidAbove(size).flatMap { said in
        Way.allCases.map { KeyboardGoes(kind: kind, size: size, said: said, way: $0) }
      }
    }
  }
}
