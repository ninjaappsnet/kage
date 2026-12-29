import Testing
import UIKit

@testable import KageMobileKit

enum Reason {
  static let beginning = "Not sent: Claude is waiting for an answer."
  static let sizes: [UIContentSizeCategory] = [
    .large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
  ]
}

enum Arrow {
  static let label = "Jump to Newest"

  @MainActor
  static func whereTheReaderIsFurtherUp(_ size: UIContentSizeCategory) async throws -> ShownCard {
    let card = try await ShownCard(showing: ChatPages.talk(40).page(1...40), answering: .withPlans())
    try card.fillsTheScreen()
    card.use(size)
    _ = try await card.chat.box()
    await card.app.window.waits(1)
    try readsFurtherUp(card)
    try #require(await card.reader.finds(label) != nil, "nothing leads back to the end")
    return card
  }

  @MainActor
  static func readsFurtherUp(_ card: ShownCard) throws {
    let messages = try #require(card.app.window.first(UICollectionView.self))
    messages.setContentOffset(CGPoint(x: 0, y: messages.contentOffset.y - 1_000), animated: false)
  }
}

extension WrittenIn {
  /// SwiftUI reads a line's wheel first: "In progress, Claude is working…".
  func says(_ words: String) -> NSObject? { element { $0.contains(words) } }

  func hint(names words: String) async -> Bool {
    await window.becomes(within: 3) { element("Send")?.accessibilityHint?.contains(words) == true }
  }

  func isAway(_ words: String) async -> Bool {
    await window.becomes(within: 3) { says(words) == nil }
  }

  /// It is there again, whole, once the box stands still.
  func isBack(_ words: String) async throws -> Bool {
    _ = await window.becomes(within: 3) { says(words) != nil }
    await rests()
    return try isWhole(says(words))
  }

  func isOff(_ label: String) -> Bool {
    element(label)?.accessibilityTraits.contains(.notEnabled) != false
  }

  /// Sends the draft and has the Mac refuse it.
  func comesBack(
    _ card: ShownCard, because answer: MacAnswer = .said(.notTyped(.waiting)), _ meanwhile: () throws -> Void = {}
  ) async throws {
    let send = try #require(element("Send"))
    try #require(await window.becomes { !isOff("Send") }, "Send is off")
    try #require(send.accessibilityActivate())
    try #require(await card.chat.goesOut())
    try #require(await window.becomes { box.text.isEmpty })
    try meanwhile()
    switch answer {
    case .said(let outcome): try card.chat.answer(outcome)
    case .failed(let problem): card.app.typing.answerRun(.failure(problem))
    case .refused(let refusal): card.app.typing.answerRun(.success(.refused(refusal)))
    }
  }
}

/// While one writes on a phone on its side, what stands above the box gives way whole or not at all.
@MainActor
@Suite(.serialized)
struct ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [SaidAboveTheBox.working, .notLive, .stopped], Reason.sizes)
  func theStatusLineIsAwayWhileOneWritesAndSendSaysIt(
    _ said: SaidAboveTheBox, _ size: UIContentSizeCategory
  ) async throws {
    let words = try #require(said.beginning)
    let card = try await ShownCard.chat(saying: said, size)
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      #expect(await written.isAway(words), "it is still there: \(card.reader.labels.suffix(8))")
      #expect(await written.hint(names: words), "\(written.element("Send")?.accessibilityHint ?? "no hint")")
      #expect(written.element("Open Terminal") == nil, "its button is still there")
      try await written.putsTheKeyboardAway()
      #expect(try await written.isBack(words), "\(written.places)")
      #expect(await !written.hint(names: words), "Send still says it: \(words)")
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func whatChangedMeanwhileIsSaidByTheHintAndThenByTheLine() async throws {
    let card = try await ShownCard.chat(saying: .working)
    try await card.writesOnItsSide { written in
      #expect(await written.isAway("Claude is working…"))
      card.app.mac.end()
      #expect(await written.hint(names: "Not live."), "\(written.element("Send")?.accessibilityHint ?? "no hint")")
      #expect(written.says("Not live.") == nil)
      #expect(written.box.isFirstResponder && written.keyboard.isUp, "losing the connection put the keyboard away")
      try await written.putsTheKeyboardAway()
      #expect(try await written.isBack("Not live."), "\(card.reader.labels.suffix(8))")
      #expect(written.says("Claude is working…") == nil, "the old words came back")
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func turnedUprightTheStatusLineIsBackOverTheKeyboard() async throws {
    let card = try await ShownCard.chat(saying: .working)
    var written: WrittenIn?
    try await card.writesOnItsSide {
      written = $0
      #expect(await $0.isAway("Claude is working…"))
    }
    let upright = try #require(written)
    try #require(await card.app.window.becomes { upright.keyboard.isUp })
    #expect(try await upright.isBack("Claude is working…"), "\(upright.places)")
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: Reason.sizes)
  func whatIsToldOverAFileIsAwayAndTheTitleBarKeepsItsPlace(_ size: UIContentSizeCategory) async throws {
    try await ShownCard.overAFile(size) { card, written in
      let bar = try written.titleBar()
      try await card.list([], waiting: ClaudeWaiting(kind: .permission, words: "Bash"))
      let asks = "Claude asks you something."
      #expect(await written.hint(names: asks), "\(written.element("Send")?.accessibilityHint ?? "no hint")")
      #expect(await written.isAway(asks))
      #expect(written.element("Show Chat") == nil)
      await written.rests()
      let (barNow, room) = try (written.titleBar(), written.places)
      #expect(barNow == bar, "the title bar went from \(bar) to \(barNow), \(room)")
      try #require(await card.app.window.becomes { written.element("notes.txt") != nil })
      try await written.putsTheKeyboardAway()
      try await written.expectsWhatIsTold(asks, before: "Show Chat", size)
      #expect(try written.titleBar() == bar)
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: Reason.sizes, ["Shorter, please", "one\ntwo\nthree\nfour"])
  func whyAMessageCameBackIsShownWhole(_ size: UIContentSizeCategory, _ draft: String) async throws {
    let card = try await ShownCard.chat(saying: .working, size)
    try await card.writesOnItsSide { written in
      await written.write(draft)
      try await written.comesBack(card)
      let isShown = await card.app.window.becomes(within: 3) {
        (try? written.isWhole(written.says(Reason.beginning))) == true
      }
      #expect(isShown, "\(written.says(Reason.beginning)?.accessibilityFrame ?? .null), \(written.places)")
      await written.rests()
      #expect(written.box.text == draft)
      for label in ["Send", "Open Terminal"] {
        #expect(try written.isWhole(written.element(label)), "\(label): \(written.places)")
      }
      #expect(try written.isBetweenTitleAndKeyboard(written.box.frameInWindow), "\(written.places)")
      #expect(written.box.isFirstResponder == written.keyboard.isUp)

      if !written.keyboard.isUp { try await written.takesTheKeyboard() }
      let goesAgain = await card.app.window.becomes(within: 2) { !written.box.isFirstResponder }
      #expect(!goesAgain, "the keyboard went away a second time")
      #expect(written.box.text == draft)
      #expect(written.isTypedLineInSight, "\(written.places)")
      if let reason = written.says(Reason.beginning) {
        #expect(
          try written.isWhole(reason),
          "the reason is cut: \(reason.accessibilityFrame), \(written.places)")
      } else {
        #expect(await written.hint(names: Reason.beginning), "\(written.element("Send")?.accessibilityHint ?? "none")")
        try await written.putsTheKeyboardAway()
        #expect(try await written.isBack(Reason.beginning), "\(written.places)")
        try await written.takesTheKeyboard()
      }
      written.box.insertText("!")
      #expect(await written.isAway(Reason.beginning))
      try await written.putsTheKeyboardAway()
      #expect(written.says(Reason.beginning) == nil, "a letter didn't take the reason away")
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .onAPhone, arguments: [nil, ClaudeWaiting(kind: .permission, words: "Bash")],
    [UIContentSizeCategory.extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
  func whyAMessageCameBackIsShownWholeOverAFile(_ waiting: ClaudeWaiting?, _ size: UIContentSizeCategory) async throws {
    try await ShownCard.overAFile(size, waiting: waiting) { card, written in
      let bar = try written.titleBar()
      await written.write("Shorter, please")
      try await written.comesBack(card)
      #expect(try await written.isBack(Reason.beginning), "\(written.places)")
      #expect(!written.keyboard.isUp && !written.box.isFirstResponder, "the keyboard stays over it")
      #expect(try written.isWhole(written.element("Send")), "\(written.places)")
      #expect(try written.titleBar() == bar)
      try await written.takesTheKeyboard()
      #expect(await written.isAway(Reason.beginning))
      #expect(written.box.isFirstResponder && written.keyboard.isUp)
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func aTapWhereReturnStoodDoesNothingForAMoment() async throws {
    let card = try await ShownCard.chat(saying: .working, .extraExtraExtraLarge)
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      try await written.comesBack(card) { written.box.insertText("and friendlier") }
      try #require(await card.app.window.becomes { !written.box.isFirstResponder }, "the keyboard stays")
      #expect(await card.app.window.becomes { written.box.text == "Shorter, please\nand friendlier" })
      #expect(try await written.isBack(Reason.beginning), "\(written.places)")
      let said = card.app.typing.said.count
      let buttons = ["Send", "Open Terminal"]
      for label in buttons { #expect(written.isOff(label), "\(label) takes a tap at once") }
      await card.app.clock.advance(by: .milliseconds(699))
      await card.passes()
      for label in buttons { #expect(written.isOff(label), "\(label) takes a tap after 699 ms") }
      #expect(card.app.typing.said.count == said)
      await card.app.clock.advance(by: .milliseconds(1))
      for label in buttons {
        #expect(await card.app.window.becomes(within: 3) { !written.isOff(label) }, "\(label) is off after 700 ms")
      }
      try #require(written.element("Send")?.accessibilityActivate() == true)
      #expect(await card.app.window.becomes { card.app.typing.said.count == said + 1 })
      #expect(card.app.typing.said.last?.message.text == "Shorter, please\nand friendlier")
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .onAPhone, arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theArrowToTheNewestMessageIsAwayWhileOneWrites(_ size: UIContentSizeCategory) async throws {
    let card = try await Arrow.whereTheReaderIsFurtherUp(size)
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      #expect(await written.isAway(Arrow.label), "\(written.element(Arrow.label)?.accessibilityFrame ?? .null)")
      try await written.putsTheKeyboardAway()
      #expect(await card.app.window.becomes(within: 3) { written.says(Arrow.label) != nil }, "it doesn't come back")
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func inAShortChatAtTheLargestTextNoArrowStandsUnderTheTitleBar() async throws {
    let card = try await ShownCard.chat(saying: .working, .accessibilityExtraExtraExtraLarge)
    try await card.writesOnItsSide { written in
      for draft in ["Shorter, please", "one\ntwo\nthree\nfour"] {
        await written.write(draft)
        #expect(await written.isAway(Arrow.label), "\(written.element(Arrow.label)?.accessibilityFrame ?? .null)")
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func withAHardwareKeyboardTheArrowStays() async throws {
    let card = try await Arrow.whereTheReaderIsFurtherUp(.large)
    try await card.writesOnItsSide(.away) { written in
      await written.write("Shorter, please")
      await card.app.window.waits(1)
      #expect(written.says(Arrow.label) != nil)
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func withAHardwareKeyboardNothingGivesWay() async throws {
    let card = try await ShownCard.chat(saying: .working)
    try await card.writesOnItsSide(.away) { written in
      #expect(try await written.isBack("Claude is working…"), "\(written.places)")
      await written.write("Shorter, please")
      try await written.comesBack(card)
      #expect(try await written.isBack(Reason.beginning), "\(written.places)")
      #expect(written.box.isFirstResponder, "the app took the keyboard away")
      #expect(!written.isOff("Send"))
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func aCardsOwnFieldKeepsTheKeyboardWhenAMessageComesBack() async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    let field = try await card.ownWords()
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      try await written.comesBack(card) { try #require(field.becomeFirstResponder()) }
      _ = await card.app.window.becomes(within: 2) { !field.isFirstResponder }
      #expect(field.isFirstResponder && written.keyboard.isUp, "the card's field lost the keyboard")
      #expect(written.box.text == "Shorter, please")
    }
  }
}
