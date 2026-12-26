import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// A person who scrolls, types, turns the phone and changes the text size in no order at all. Allow Once is on only
/// when every part of every line was in sight while the card stood still. In the order of 17, End passed a line.
extension ChatTurnedCardTests {
  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: [17, 6, 2, 4, 12])
  func inAnyOrderOfStepsAllowOnceIsOnOnlyWhenEveryLineWasShown(_ seed: Int) async throws {
    let walk = try await CardWalk(seed)
    do {
      for step in 0..<32 {
        try await walk.takes(step)
        let (missing, moves) = (walk.missing, walk.movesByItself)
        #expect(moves.isEmpty, "the card moved on by itself, \(moves), \(walk.trace)")
        #expect(!walk.card.isOn("Allow Once") || missing.isEmpty, "never in sight: \(missing), \(walk.trace)")
      }
    } catch {
      try await walk.ends()
      throw error
    }
    try await walk.ends()
  }
}

private struct SeededNumbers: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var number = state
    number = (number ^ (number >> 30)) &* 0xBF58_476D_1CE4_E5B9
    number = (number ^ (number >> 27)) &* 0x94D0_49BB_1331_11EB
    return number ^ (number >> 31)
  }
}

@MainActor
private final class CardWalk {
  private static let sizes = [
    UIContentSizeCategory.large, .small, .extraExtraExtraLarge, .accessibilityLarge,
    .accessibilityExtraExtraExtraLarge,
  ]

  let card: ShownCard
  private(set) var trace: [String] = []
  private var numbers: SeededNumbers
  private var isOnItsSide = false
  private let watching: StandstillLooks
  private let keyboard: ScreenKeyboard

  init(_ seed: Int) async throws {
    numbers = SeededNumbers(state: UInt64(seed) &* 7_919)
    keyboard = try ScreenKeyboard(staysAway: !seed.isMultiple(of: 3))
    (card, watching) = try await ShownCard.watched(LongCard.shorter(40, isChange: seed.isMultiple(of: 2)), of: 40)
  }

  nonisolated deinit {}

  var missing: [Int] { watching.missing(of: 40) }

  var movesByItself: [String] { watching.movesByItself() }

  func ends() async throws {
    watching.ends()
    if isOnItsSide { try await card.turn(to: .portrait) }
  }

  func takes(_ step: Int) async throws {
    let field = try #require(card.fields.last)
    let last = field.isFirstResponder ? 20 : 16
    watching.thePersonDoesSomething()
    let name = try await steps(Int.random(in: 0..<last, using: &numbers), field)
    trace.append("\(step) \(name)")
    await card.rests()
    for _ in 0..<2 {
      await card.settle()
      await card.passes()
    }
  }

  private func steps(_ number: Int, _ field: UITextView) async throws -> String {
    switch number {
    case 0...4: try card.scroll(by: card.seen().height * 0.8)
    case 5: try card.scroll(by: -card.seen().height * 0.8)
    case 6, 7:
      isOnItsSide.toggle()
      try await card.turn(to: isOnItsSide ? .landscapeRight : .portrait)
    case 8, 9: card.use(Self.sizes[Int.random(in: 0..<Self.sizes.count, using: &numbers)])
    case 10...15: return try await stepsInTheMessageBox(number, field)
    default: return try await stepsInTheField(number, field)
    }
    return ["down", "up", "turn", "size"][number < 5 ? 0 : number == 5 ? 1 : number < 8 ? 2 : 3]
  }

  private func stepsInTheMessageBox(_ number: Int, _ field: UITextView) async throws -> String {
    let box = try await card.chat.box()
    switch number {
    case 10:
      if box.isFirstResponder { box.resignFirstResponder() } else { box.becomeFirstResponder() }
      return "the message box takes or leaves the keyboard"
    case 11, 12:
      if !box.isFirstResponder {
        box.becomeFirstResponder()
        await card.rests()
        watching.thePersonDoesSomething()
      }
      try KeyPresses.press(.tab, holding: .shift, in: card.app.window.window)
      _ = await card.app.window.becomes(within: 0.5) { field.isFirstResponder }
      return "Shift-Tab"
    case 13:
      box.insertText("one\ntwo\nthree\n")
      return "the message box grows"
    case 14:
      if try card.seen().contains(field.frameInWindow) { field.becomeFirstResponder() }
      return "a tap on the field"
    default: return "nothing"
    }
  }

  private func stepsInTheField(_ number: Int, _ field: UITextView) async throws -> String {
    switch number {
    case 16, 17:
      try KeyPresses.press(.keyboardEnd, in: card.app.window.window)
      if Bool.random(using: &numbers) { try KeyPresses.press(.keyboardEnd, in: card.app.window.window) }
      _ = await card.app.window.becomes(within: 2) { false }
      return "End"
    case 18:
      for _ in 0..<Int.random(in: 1...3, using: &numbers) {
        try KeyPresses.press(.keyboardPageDown, in: card.app.window.window)
      }
      return "Page Down"
    default:
      if field.text.isEmpty {
        field.insertText(String(repeating: "between green and blue ", count: 4))
      } else {
        field.selectAll(nil)
        field.deleteBackward()
      }
      return "types or clears"
    }
  }
}
