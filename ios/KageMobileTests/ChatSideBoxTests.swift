import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum DraftOnItsSide: CaseIterable {
  case oneLine
  case fourLines
  case fortyLines

  var words: String {
    switch self {
    case .oneLine: "Shorter, please"
    case .fourLines: "one\ntwo\nthree\nfour"
    case .fortyLines: (1...40).map { "line \($0)" }.joined(separator: "\n")
    }
  }
}

extension WrittenIn {
  /// As high as its lines, up to the most the box ever has, where they fit; else as high as the room.
  fileprivate func isAsHighAsItMay() throws -> Bool {
    let lines = box.sizeThatFits(CGSize(width: box.bounds.width, height: .infinity)).height
    let isLarge = box.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    let most = (isLarge ? 3 : 6) * (box.font?.lineHeight ?? 0) + 16
    let (wanted, room) = try (min(lines, most).rounded(.up), room())
    let height = room.upperBound - room.lowerBound
    if wanted <= height - 16 { return abs(box.bounds.height - wanted) <= 1 }
    return box.bounds.height <= height + 1 && box.bounds.height >= height - 17
  }

  func expectsAllInSight(_ name: String, at place: SourceLocation = #_sourceLocation) throws {
    #expect(isTypedLineInSight, "\(name): the line is cut: \(places)", sourceLocation: place)
    #expect(
      try isBetweenTitleAndKeyboard(box.frameInWindow), "\(name): the box is cut: \(places)", sourceLocation: place)
    #expect(
      try isWhole(element("Send")), "\(name): Send is cut: \(places)", sourceLocation: place)
  }

  fileprivate func expectsItsTextSize(_ size: UIContentSizeCategory, _ name: String) throws {
    let height = try room().upperBound - room().lowerBound
    let isCapped = height < MeasuredRoom.forTheLargestTexts && size > .accessibilityExtraLarge
    let drawn = UIFont.preferredFont(
      forTextStyle: .body,
      compatibleWith: UITraitCollection(preferredContentSizeCategory: isCapped ? .accessibilityExtraLarge : size))
    #expect(box.font?.pointSize == drawn.pointSize, "\(name): drawn at \(box.font?.pointSize ?? 0)")
  }
}

/// On a phone on its side the line being typed, its box and Send stand whole over the keyboard.
@MainActor
@Suite(.serialized)
struct ChatSideBoxTests {
  @Test(.timeLimit(.minutes(10)), .onAPhone, arguments: SaidAboveTheBox.allCases)
  func theTypedLineItsBoxAndSendAreWholeAtEveryTextSize(_ said: SaidAboveTheBox) async throws {
    let card = try await ShownCard.chat(saying: said)
    try await card.writesOnItsSide { written in
      let screen = card.app.window.window.bounds.width
      let expected = try #require(MeasuredRoom.bySideOfTheScreen[screen], "a phone nobody measured: \(screen)")
      let room = try written.room()
      try #require(abs(room.upperBound - room.lowerBound - expected) <= 1, "\(written.places)")
      for size in DynamicTypeSize.allCases.map(UIContentSizeCategory.init) {
        card.use(size)
        for draft in DraftOnItsSide.allCases {
          let name = "\(said), \(size.rawValue), \(draft)"
          await written.write(draft.words)
          try written.expectsAllInSight(name)
          #expect(try written.isAsHighAsItMay(), "\(name): the box is \(written.box.bounds.height) high")
          try written.expectsItsTextSize(size, name)
          #expect(written.box.isFirstResponder && written.keyboard.isUp, "\(name): the keyboard went")
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(10)), .onAPhone, arguments: [false, true])
  func soTheyAreOverAFileClaudeNamed(_ isAsked: Bool) async throws {
    let waiting = isAsked ? ClaudeWaiting(kind: .permission, words: "Bash") : nil
    try await ShownCard.overAFile(waiting: waiting) { card, written in
      for size in DynamicTypeSize.allCases.map(UIContentSizeCategory.init) {
        card.use(size)
        for draft in DraftOnItsSide.allCases {
          let name = "a file, asks \(isAsked), \(size.rawValue), \(draft)"
          await written.write(draft.words)
          try written.expectsAllInSight(name)
          #expect(try written.isAsHighAsItMay(), "\(name): the box is \(written.box.bounds.height) high")
          try written.expectsItsTextSize(size, name)
          #expect(try written.isWhole(written.element("Insert Path")), "\(name): Insert Path")
        }
      }
    }
  }

  @Test(
    .timeLimit(.minutes(5)), .onAPhone,
    arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
  func theLineWithTheCursorIsInSightAfterEveryLetterAndLine(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.chat(saying: .working, size)
    try await card.writesOnItsSide { written in
      for letter in "Please make it shorter\nand\nfriendlier\nthan it\n\nwas" {
        written.box.insertText(String(letter))
        let isInSight = await card.app.window.becomes(within: 1) { written.isTypedLineInSight }
        #expect(isInSight, "after \(written.box.text.debugDescription): \(written.places)")
      }
      written.box.selectedRange = NSRange(location: 0, length: 0)
      written.box.insertText("So")
      #expect(await card.app.window.becomes(within: 1) { written.isTypedLineInSight }, "\(written.places)")
    }
  }

  @Test(.timeLimit(.minutes(5)), .onAPhone, arguments: DraftOnItsSide.allCases)
  func turningThePhoneKeepsTheDraftTheCursorAndTheKeyboard(_ draft: DraftOnItsSide) async throws {
    let card = try await ShownCard.chat(saying: .working)
    let box = try await card.chat.box()
    let written = WrittenIn(
      window: card.app.window, box: box, page: card.app.window.window, keyboard: try ScreenKeyboard())
    try await written.takesTheKeyboard()
    await written.write(draft.words)
    let cursor = NSRange(location: draft.words.count - 3, length: 0)
    box.selectedRange = cursor
    let check = { (name: String) in
      try #require(await card.app.window.becomes { written.keyboard.isUp }, "\(name): no keyboard")
      await written.rests()
      #expect(box.window != nil && box.isFirstResponder, "\(name): the box lost the keyboard")
      #expect(box.text == draft.words && box.selectedRange == cursor, "\(name): \(box.selectedRange)")
      try written.expectsAllInSight(name)
    }
    try await card.onItsSide {
      try await check("on its side")
      card.use(.accessibilityExtraExtraExtraLarge)
      await written.rests()
      try await check("on its side, at the largest text")
      card.use(.large)
      await written.rests()
      try await check("on its side, at the ordinary text again")
    }
    try await check("upright again")
  }

  /// iOS announces such a keyboard without a height, and the box follows the one on the screen.
  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [false, true])
  func aKeyboardAskedForDuringTheTurnLeavesTheBoxWholeAboveIt(_ isOverAFile: Bool) async throws {
    let turns = { (card: ShownCard, written: WrittenIn) async throws in
      for (name, orientation) in [("upright", UIInterfaceOrientationMask.portrait), ("on its side", .landscapeRight)] {
        try await written.putsTheKeyboardAway()
        try await card.app.window.turn(to: orientation, waitsForItsEnd: false)
        #expect(card.app.window.isTurning, "\(name): the turn is over")
        try await written.takesTheKeyboard()
        try written.expectsAllInSight(name)
      }
    }
    if isOverAFile {
      try await ShownCard.overAFile { try await turns($0, $1) }
    } else {
      let card = try await ShownCard.chat(saying: .nothing)
      try await card.writesOnItsSide { try await turns(card, $0) }
    }
  }
}
