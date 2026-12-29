import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// The keyboard comes on the screen, and the system scrolls to the field that has it. The card stays where it is read.
extension ChatTurnedCardTests {
  @Test(.timeLimit(.minutes(2)), arguments: KeyboardRow.moved)
  func aCardStaysAtItsLineWhenTheKeyboardComesForItsField(_ row: KeyboardRow) async throws {
    try await staysAtItsLine(row, isTried: true)
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: KeyboardRow.movedOnAPhone)
  func onAPhoneACardStaysAtItsLineWhenTheKeyboardComesForItsField(_ row: KeyboardRow) async throws {
    try await staysAtItsLine(row, isTried: true)
  }

  @Test(.timeLimit(.minutes(2)), .enabled("an iPad") { await isPad() }, arguments: KeyboardRow.movedOnAPhone)
  func onAnIPadACardStaysAtItsLineOnTheWaysOfAPhone(_ row: KeyboardRow) async throws {
    try await staysAtItsLine(row, isTried: false)
  }

  @Test(.timeLimit(.minutes(2)), arguments: KeyboardRow.others)
  func aCardStaysAtItsLineOnTheOtherWaysOfTheKeyboard(_ row: KeyboardRow) async throws {
    try await staysAtItsLine(row, isTried: false)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.change, .questions])
  func aCardOfAnotherKindStaysAtItsLineWhenTheKeyboardComesForItsField(_ kind: LongCard) async throws {
    try await staysAtItsLine(KeyboardRow(route: .handoverByCode, hasHardware: false, types: true), kind, isTried: true)
  }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: [true, false], [true, false])
  func aPhoneTurnedAfterTheTypedLineWasLeftKeepsTheLineInEveryLook(
    _ hasHardware: Bool, _ types: Bool
  ) async throws {
    try await HardwareKeyboard.with(hasHardware) {
      let run = try await CardAndKeyboard()
      try await run.begins(.turnedAfterScrollingAway, types: types)
      let card = run.card
      let before = try card.linesInSight().first
      let places = try DrawnPlaces(of: card, for: run.field)
      do {
        try await run.ends(.turnedAfterScrollingAway)
      } catch {
        places.ends()
        try await card.turn(to: .portrait)
        throw error
      }
      places.ends()
      let after = try card.linesInSight().first
      try await card.turn(to: .portrait)
      try #require(places.looks > 20, "\(places.looks) looks")
      #expect(before == 1 && after == 1, "line \(before) was the first in sight, then \(after)")
      #expect(places.firstLines == [1], "looks found the lines \(places.firstLines.sorted()) first")
    }
  }

  private func staysAtItsLine(_ row: KeyboardRow, _ kind: LongCard = .command, isTried: Bool) async throws {
    try await HardwareKeyboard.with(row.hasHardware) {
      let run = try await CardAndKeyboard(kind)
      try await run.begins(row.route, types: row.types)
      let (before, stood) = try (run.card.linesInSight().first, run.card.offsetFromTheBar())
      #expect(before == 1, "it left its first line before the last step")
      let places = try DrawnPlaces(of: run.card, for: run.field)
      try await run.ends(row.route)
      places.ends()
      let after = try run.card.linesInSight().first
      if isTried { try #require(places.timesTheKeyboardCame > 0, "the keyboard never came for the card's field") }
      try #require(places.looks > 20, "\(places.looks) looks")
      #expect(after == before, "line \(before) was the first in sight, then \(after)")
      #expect(places.firstLines == [1], "looks found the lines \(places.firstLines.sorted()) first")
      #expect(
        places.farthestFromItsLine <= 1,
        "it stood at \(stood), looks found it \(places.farthestFromItsLine) from there")
      #expect(abs(try run.card.offsetFromTheBar() - stood) <= 1, "it stood at \(stood)")
    }
  }
}
