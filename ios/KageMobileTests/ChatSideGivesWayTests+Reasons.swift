import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum ToldAt: CaseIterable {
  case theChat
  case aFile
  case aFileWhileClaudeAsks
}

private enum Expected {
  /// Why a message came back is drawn no larger on a phone on its side.
  static let largestLetters = UIContentSizeCategory.accessibilityExtraLarge
  /// The mark for more words stands in the last points of what scrolls.
  static let mark: CGFloat = 24
  static let permission = ClaudeWaiting(kind: .permission, words: "Bash")
  static let asks = "Claude asks you something."
  static let waits = "Claude asks for permission in the terminal."

  static func line(_ style: UIFont.TextStyle, _ size: UIContentSizeCategory) -> CGFloat {
    let size = min(size, largestLetters)
    return UIFont.preferredFont(
      forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
    ).lineHeight
  }
}

extension WrittenIn {
  /// Something is drawn at the end of what scrolls, in its upper or its lower half.
  private func hasAMark(_ scroll: UIScrollView, below: Bool) -> Bool {
    let shown = scroll.frameInWindow
    let half = CGRect(
      x: shown.maxX - Expected.mark, y: below ? shown.midY : shown.minY, width: Expected.mark, height: shown.height / 2)
    let window = window.window
    let scale = window.traitCollection.displayScale
    let image = PixelImage(size: window.bounds.size, scale: scale) { context in
      UIGraphicsPushContext(context)
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      UIGraphicsPopContext()
    }
    let area = CGRect(
      x: half.minX * scale, y: half.minY * scale, width: half.width * scale, height: half.height * scale)
    let tones = (image?.pixels(in: area) ?? []).compactMap { $0.max() }
    guard let lightest = tones.max(), let darkest = tones.min() else { return false }
    return lightest - darkest > 60
  }

  fileprivate func scrolls(_ scroll: UIScrollView, to offset: CGFloat) async {
    scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
    await window.standsStill { [scroll.contentOffset.y] }
  }

  /// The reason begins in sight and is whole, or takes all the room there is and says that more of it lies below.
  fileprivate func expectsTheReason(
    _ reason: String, hasTerminal: Bool, _ size: UIContentSizeCategory, _ name: String
  ) async throws {
    _ = await window.becomes(within: 3) { says(reason) != nil }
    await rests()
    let words = try #require(says(reason), "\(name): VoiceOver doesn't read all of it")
    let place = words.accessibilityFrame
    let (seen, room) = (inSight(words), try room())
    #expect(place.minY >= room.lowerBound - 1 && seen.minY <= place.minY + 1, "\(name): its beginning isn't in sight")
    #expect(seen.maxY <= room.upperBound + 1, "\(name): \(places)")
    #expect(try isBetweenTitleAndKeyboard(box.frameInWindow), "\(name): the box is cut: \(places)")
    for label in ["Send"] + (hasTerminal ? ["Open Terminal"] : []) {
      #expect(try isWhole(element(label)), "\(name): \(label) is cut")
    }
    if try isWhole(words) { return }

    let line = Expected.line(.subheadline, size)
    #expect(seen.height >= 2 * line - 1, "\(name): \(seen.height) points of a line of \(line)")
    #expect(box.bounds.height < 2 * (box.font?.lineHeight ?? 0) + 16, "\(name): the box keeps \(box.bounds.height)")
    let scroll = try #require(scroll(cutting: words), "\(name): no finger can scroll it")
    await expectsTheMarks(scroll, from: place.minY - scroll.frameInWindow.minY, line, name)
  }

  /// What is told over a file without a reason: whole with its button, or from its first line and with the mark.
  func expectsWhatIsTold(_ words: String, before button: String, _ size: UIContentSizeCategory) async throws {
    _ = await window.becomes(within: 3) { says(words) != nil }
    await rests()
    let told = try #require(says(words))
    let place = told.accessibilityFrame
    if try isWhole(told), try isWhole(element(button)) { return }
    let line = UIFont.preferredFont(
      forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
    ).lineHeight
    let (seen, room) = (inSight(told), try room())
    #expect(place.minY >= room.lowerBound - 1 && seen.minY <= place.minY + 1 && seen.height >= line - 1, "\(seen)")
    let scroll = try #require(scroll(cutting: told), "no finger can scroll it")
    await expectsTheMarks(scroll, from: place.minY - scroll.frameInWindow.minY, line, "\(words), \(size.rawValue)")
  }

  func expectsTheMarkToStay(_ reason: String) async throws {
    let words = try #require(says(reason))
    let scroll = try #require(scroll(cutting: words), "no finger can scroll it")
    await window.waits(2)
    #expect(hasAMark(scroll, below: true), "the mark goes by itself")
  }

  private func expectsTheMarks(_ scroll: UIScrollView, from top: CGFloat, _ line: CGFloat, _ name: String) async {
    #expect(hasAMark(scroll, below: true), "\(name): nothing says that more lies below")
    #expect(!hasAMark(scroll, below: false), "\(name): it says that something lies above")

    let end = scroll.contentSize.height - scroll.bounds.height
    let shown = ((scroll.bounds.height - top) / line).rounded(.down)
    let betweenLines = (1...3).map { top + (shown + CGFloat($0)) * line - scroll.bounds.height }.first { $0 < end - 1 }
    if let betweenLines, betweenLines > 1 {
      await scrolls(scroll, to: betweenLines)
      #expect(hasAMark(scroll, below: true), "\(name): cut between two lines, nothing says that more lies below")
      #expect(hasAMark(scroll, below: false), "\(name): nothing says that more lies above")
    }
    await scrolls(scroll, to: end)
    #expect(!hasAMark(scroll, below: true), "\(name): at its end it says that more lies below")
    #expect(hasAMark(scroll, below: false), "\(name): at its end nothing says that more lies above")
    await scrolls(scroll, to: 0)
  }
}

extension ShownCard {
  fileprivate static func told(
    _ place: ToldAt, _ size: UIContentSizeCategory, _ body: (ShownCard, WrittenIn) async throws -> Void
  ) async throws {
    switch place {
    case .theChat:
      let card = try await ShownCard.chat(saying: .working, size)
      try await card.writesOnItsSide { try await body(card, $0) }
    case .aFile: try await overAFile(size, body)
    case .aFileWhileClaudeAsks: try await overAFile(size, waiting: Expected.permission, body)
    }
  }

  fileprivate var notice: ChatSendState.Notice? { app.state.projects.chatSend.notices.values.first }
}

/// A reason stands above the box from its first line, and what is longer than the room scrolls and says so.
extension ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(10)), arguments: ToldAt.allCases, Reason.sizes)
  func everyReasonIsInSightFromItsFirstLine(_ place: ToldAt, _ size: UIContentSizeCategory) async throws {
    UIView.setAnimationsEnabled(false)
    defer { UIView.setAnimationsEnabled(true) }
    for answers in MacAnswer.inPartsWithinAQuietConnectionsPatience {
      try await ShownCard.told(place, size) { card, written in
        var written = written
        written.framesAtRest = 8
        for answer in answers {
          let name = "\(place), \(size.rawValue), \(answer)"
          try await written.takesTheKeyboard()
          await written.write("Shorter, please")
          #expect(await card.app.window.becomes(within: 3) { card.notice == nil }, "\(name): the last reason stays")
          try await written.comesBack(card, because: answer)
          try #require(await card.app.window.becomes { card.notice != nil }, "\(name): no reason came")
          let notice = try #require(card.notice)
          try await written.expectsTheReason(notice.text, hasTerminal: notice.offersTerminal, size, name)
          #expect(written.box.text == "Shorter, please", "\(name)")
          await card.app.clock.advance(by: .milliseconds(700))
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ToldAt.allCases)
  func aTallDraftLeavesTheReasonItsRoom(_ place: ToldAt) async throws {
    let size = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    try await ShownCard.told(place, size) { card, written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .long)
      try #require(await card.app.window.becomes { card.notice != nil })
      let notice = try #require(card.notice)
      try await written.expectsTheReason(notice.text, hasTerminal: notice.offersTerminal, size, "\(place), four lines")
      try await written.expectsTheMarkToStay(notice.text)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func theFirstLetterTakesTheReasonAwayAndWhatIsToldOverTheFileBeginsAtItsTop() async throws {
    let size = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    try await ShownCard.overAFile(size, waiting: Expected.permission) { card, written in
      await written.write("Shorter, please")
      try await written.comesBack(card, because: .long)
      _ = await card.app.window.becomes(within: 3) { !written.keyboard.isUp }
      if let words = card.notice.flatMap({ written.says($0.text) }),
        let scroll = written.scroll(cutting: words)
      {
        await written.scrolls(scroll, to: scroll.contentSize.height - scroll.bounds.height)
      }
      try await written.takesTheKeyboard()
      written.box.insertText("!")
      #expect(await card.app.window.becomes(within: 3) { card.notice == nil })
      try await written.putsTheKeyboardAway()
      let asks = try #require(written.says(Expected.asks))
      let (place, seen, room) = (asks.accessibilityFrame, written.inSight(asks), try written.room())
      #expect(place.minY >= room.lowerBound - 1 && seen.minY <= place.minY + 1, "\(place), in sight \(seen)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aReasonsLettersHaveTheirLargestSizeOnlyOnAPhoneOnItsSide() async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    let larger = [UIContentSizeCategory.accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
    let height = { (written: WrittenIn, size: UIContentSizeCategory) async throws -> CGFloat in
      card.use(size)
      await written.rests()
      return try #require(written.says(Reason.beginning)).accessibilityFrame.height
    }
    var written: WrittenIn?
    try await card.writesOnItsSide {
      written = $0
      await $0.write("Shorter, please")
      try await $0.comesBack(card)
      try await $0.putsTheKeyboardAway()
      let largest = try await height($0, Expected.largestLetters)
      for size in larger { #expect(try await height($0, size) == largest, "\(size.rawValue)") }
    }
    let upright = try #require(written)
    try await upright.putsTheKeyboardAway()
    let there = try await height(upright, Expected.largestLetters)
    for size in larger { #expect(try await height(upright, size) > there, "upright, \(size.rawValue)") }
  }

  @Test(.timeLimit(.minutes(2)))
  func sendSaysTheReasonAndThenTheStatus() async throws {
    let card = try await ShownCard.chat(saying: .working, .extraExtraExtraLarge)
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      try await written.comesBack(card, because: .said(.notTyped(.anotherMessage)))
      let reason = "Not sent: another message is still being typed there."
      #expect(try await written.isBack(reason), "\(written.places)")
      try await written.takesTheKeyboard()
      #expect(await written.isAway(reason))
      _ = await written.hint(names: "Claude is working…")
      let hint = try #require(written.element("Send")?.accessibilityHint)
      let (first, second) = (hint.range(of: reason), hint.range(of: "Claude is working…"))
      #expect(first != nil && second != nil && first!.upperBound <= second!.lowerBound, "\(hint)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func overAFileATapWhereReturnStoodDoesNothingForAMoment() async throws {
    try await ShownCard.overAFile(.extraExtraExtraLarge, waiting: Expected.permission) { card, written in
      await written.write("Shorter, please")
      try await written.comesBack(card)
      try #require(await card.app.window.becomes { !written.box.isFirstResponder }, "the keyboard stays")
      #expect(try await written.isBack(Reason.beginning), "\(written.places)")
      let buttons = ["Send", "Insert Path", "Open Terminal", "Show Chat"]
      for label in buttons { #expect(written.isOff(label), "\(label) takes a tap at once") }
      await card.app.clock.advance(by: .milliseconds(699))
      await card.passes()
      for label in buttons { #expect(written.isOff(label), "\(label) takes a tap after 699 ms") }
      await card.app.clock.advance(by: .milliseconds(1))
      for label in buttons {
        #expect(await card.app.window.becomes(within: 3) { !written.isOff(label) }, "\(label) is off after 700 ms")
      }
    }
  }
}

/// The bar that says what only the terminal can answer gives way as the status line does.
extension ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(2)), arguments: Reason.sizes)
  func theBarOfWhatClaudeWaitsForIsAwayWhileOneWrites(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.chat(saying: .nothing, size)
    try await card.list([], waiting: Expected.permission)
    try #require(await card.reader.finds(Expected.waits) != nil, "\(card.reader.labels)")
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      #expect(await written.isAway(Expected.waits), "it is still there: \(card.reader.labels.suffix(8))")
      #expect(written.element("Open Terminal") == nil, "its button is still there")
      #expect(await written.hint(names: Expected.waits), "\(written.element("Send")?.accessibilityHint ?? "none")")
      #expect(written.element("Send")?.accessibilityHint?.contains("Bash") == false, "the hint has Claude's own words")
      try written.expectsAllInSight("\(size.rawValue)")
      try await written.putsTheKeyboardAway()
      _ = await card.app.window.becomes(within: 3) { written.says(Expected.waits) != nil }
      await written.rests()
      let words = try #require(written.says(Expected.waits))
      let (place, room) = (words.accessibilityFrame, try written.room())
      #expect(written.inSight(words).minY <= place.minY + 1 && place.minY >= room.lowerBound - 1, "\(written.places)")
      #expect(try written.isWhole(written.element("Open Terminal")), "\(written.places)")
      #expect(await !written.hint(names: Expected.waits), "Send still says it")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aPlansWordsGoAndComeWithTheBarAndTheHintSaysThem() async throws {
    let asking = ChatPages(rows: [.step(toolUseID: "t1", name: "ExitPlanMode", summary: "")])
    let card = try await ShownCard(showing: asking.page(1...1), answering: .withPlans())
    try card.fillsTheScreen()
    try await card.list([], waiting: ClaudeWaiting(kind: .permission, words: "ExitPlanMode", reason: .planTooLong))
    try #require(await card.reader.finds(ChatPlanLine.words) != nil, "\(card.reader.labels)")
    let tooLong = ClaudeWaiting.Reason.planTooLong.words
    try await card.writesOnItsSide { written in
      #expect(await written.isAway(ChatPlanLine.words))
      for words in [Expected.waits, ChatPlanLine.words, tooLong] {
        #expect(await written.hint(names: words), "\(written.element("Send")?.accessibilityHint ?? "none")")
      }
      #expect(written.element("Send")?.accessibilityHint?.contains("ExitPlanMode") == false)
      try await written.putsTheKeyboardAway()
      #expect(await card.app.window.becomes(within: 3) { written.says(ChatPlanLine.words) != nil })
    }
  }

  @Test(.timeLimit(.minutes(5)), arguments: BesideAReason.allCases, KeyboardPlace.allCases)
  func whatStandsBesideAReasonStandsWholeOrIsAway(_ beside: BesideAReason, _ keys: KeyboardPlace) async throws {
    let card = try await ShownCard.chat(saying: beside.saysTheStatus ? .working : .nothing)
    if beside.saysTheBar { try await card.list([], waiting: Expected.permission) }
    let told = (beside.saysTheStatus ? ["Claude is working…"] : []) + (beside.saysTheBar ? [Expected.waits] : [])
    try await card.writesOnItsSide(keys) { written in
      for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
        card.use(size)
        for answer in [MacAnswer.said(.notTyped(.anotherMessage)), .long] {
          let name = "\(beside), \(keys), \(size.rawValue), \(answer)"
          if keys == .onTheScreen { try await written.takesTheKeyboard() }
          await written.write("Shorter, please")
          try await written.comesBack(card, because: answer)
          try #require(await card.app.window.becomes { card.notice != nil })
          if written.keyboard.isUp { try await written.putsTheKeyboardAway() }
          let notice = try #require(card.notice)
          try await written.expectsTheReason(notice.text, hasTerminal: notice.offersTerminal, size, name)
          let stands = told.filter { written.says($0) != nil }
          #expect(stands.isEmpty || stands == told, "\(name): only \(stands)")
          if size == .large, case .said = answer {
            #expect(stands == told, "\(name): it is away at the ordinary size")
          }
          for words in stands { #expect(try written.isWhole(written.says(words)), "\(name)") }
          if stands.isEmpty {
            for words in told { #expect(await written.hint(names: words), "\(name): nothing says \(words)") }
          }
          if beside.saysTheBar, stands.isEmpty { #expect(written.element("Open Terminal") == nil, "\(name)") }
          await card.app.clock.advance(by: .milliseconds(700))
          written.box.insertText("!")
          #expect(await card.app.window.becomes(within: 3) { card.notice == nil }, "\(name)")
          if written.keyboard.isUp { try await written.putsTheKeyboardAway() }
          for words in told {
            let isBack = await card.app.window.becomes(within: 3) { written.says(words) != nil }
            #expect(isBack, "\(name): \(words) stays away")
          }
        }
      }
    }
  }
}

nonisolated enum BesideAReason: CaseIterable {
  case theBar
  case theStatus
  case both

  var saysTheBar: Bool { self != .theStatus }
  var saysTheStatus: Bool { self != .theBar }
}
