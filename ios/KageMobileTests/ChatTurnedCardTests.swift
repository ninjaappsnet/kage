import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

/// A card whose lines are laid out anew goes on where it was read.
@MainActor
@Suite(.serialized)
struct ChatTurnedCardTests {
  private nonisolated static let sizes = [
    UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
  ]
  private static let parts: [CGFloat] = [0.1, 0.5, 0.9]

  nonisolated static func isPhone() async -> Bool { await UIDevice.current.userInterfaceIdiom == .phone }

  nonisolated static func isPad() async -> Bool { await UIDevice.current.userInterfaceIdiom == .pad }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: LongCard.allCases, sizes)
  func aTurnedPhoneKeepsTheFirstLineInSight(_ kind: LongCard, _ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.long(kind, size)
    for (part, side) in zip(Self.parts, [UIInterfaceOrientationMask.landscapeRight, .landscapeLeft, .landscapeRight]) {
      try card.scroll(toPart: part)
      await card.rests()
      try await card.keepsItsLine("at \(part), to its side") { try await card.turn(to: side) }
      try await card.keepsItsLine("at \(part), upright") { try await card.turn(to: .portrait) }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allCases, sizes)
  func aNarrowerOrWiderWindowKeepsTheFirstLineInSight(
    _ kind: LongCard, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.long(kind, size)
    let window = card.app.window.window
    let whole = window.frame
    for part in Self.parts {
      try card.scroll(toPart: part)
      await card.rests()
      try await card.keepsItsLine("at \(part), narrower") { window.frame.size.width = (whole.width * 0.7).rounded() }
      try await card.keepsItsLine("at \(part), wider") { window.frame = whole }
    }
  }

  @Test(.timeLimit(.minutes(2)), .enabled("an iPad") { await isPad() }, arguments: LongCard.allCases, sizes)
  func theListOfTabsBesideTheChatKeepsTheFirstLineInSight(
    _ kind: LongCard, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.long(kind, size)
    for part in Self.parts {
      try card.scroll(toPart: part)
      await card.rests()
      try await card.keepsItsLine("at \(part), without the list") { try await card.showsTheListOfTabs(false) }
      try await card.keepsItsLine("at \(part), with the list") { try await card.showsTheListOfTabs(true) }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: LongCard.allCases)
  func anotherTextSizeKeepsTheFirstLineInSight(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    for part in Self.parts {
      try card.scroll(toPart: part)
      await card.rests()
      for size in Self.sizes.dropFirst() + [.large] {
        try await card.keepsItsLine("at \(part), \(size.rawValue)") { card.use(size) }
      }
    }
  }

  /// One line of 5,000 characters, by its drawn rows. One piece of it is taller than the card's room on a phone on its
  /// side.
  @Test(.timeLimit(.minutes(2)), arguments: [0.1, 0.4, 0.8])
  func insideOneLongLineTheFirstRowInSightIsKeptToo(_ part: Double) async throws {
    let line = String((1...1_000).map { String(format: "%04d ", $0) }.joined().prefix(5_000))
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(.accessibilityExtraExtraExtraLarge)
    try await card.list([AllowSamples.request(1, ClaudeCommand(text: line, folder: "/p"))])
    try #require(await card.app.window.becomes { card.allowing != nil })
    let drawn = DrawnTexts()
    let projects = card.app.store.scope(state: \.projects, action: \.projects)
    let id = card.app.paired.id
    let connection: StoreOf<MacConnectionFeature>? = projects.scope(state: \.macs[id: id], action: \.macs[id: id])
    let mac = try #require(connection)
    let tab = try #require(card.app.state.projects.openTab)
    card.app.window.window.rootViewController = UIHostingController(
      rootView: drawn.watching(ChatView(store: mac, projects: projects, tab: tab)))
    let starts = Self.starts(of: line)
    try #require(await card.app.window.becomes { drawn.long.count >= starts.count - 1 }, "\(drawn.long.count)")
    await card.rests()
    let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    let window = card.app.window.window
    let whole = window.frame
    try card.scroll(toPart: part)
    await card.rests()
    for isBack in [false, true] {
      let before = try card.firstCharacter(drawn, starts)
      if isPhone {
        try await card.turn(to: isBack ? .portrait : .landscapeRight)
      } else {
        window.frame.size.width = isBack ? whole.width : (whole.width * 0.6).rounded()
      }
      await card.rests()
      let after = try card.firstCharacter(drawn, starts)
      if isPhone, !isBack {
        let tallest = drawn.long.map { ($0.rows.last?.maxY ?? 0) - ($0.rows.first?.minY ?? 0) }.max() ?? 0
        #expect(try tallest > card.seen().height, "no piece is taller than the card's room")
      }
      #expect(after <= before, "character \(before) was the first in sight, then \(after), back: \(isBack)")
      #expect(after >= before - ChatAllowWords.longestPiece, "from \(before) back to \(after)")
    }
  }

  private static func starts(of line: String) -> [Int] {
    ChatAllowWords.pieces(of: line).reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.utf16.count) }.dropLast()
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func whoeverReadsOnAfterATurnHasEveryLineOnTheScreenWhenAllowOnceComesOn(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    let window = card.app.window.window
    var (read, isLaidOutAnew) = (try card.linesInSight().whole, false)
    for _ in 0..<150 where !card.isAtItsEnd {
      try card.scroll(by: card.seen().height * 0.8)
      await card.rests()
      read.formUnion(try card.linesInSight().whole)
      guard !isLaidOutAnew, read.count >= LongCard.count / 2 else { continue }
      isLaidOutAnew = true
      if isPhone { try await card.turn(to: .landscapeRight) } else { window.frame.size.width *= 0.6 }
      await card.rests()
      read.formUnion(try card.linesInSight().whole)
    }
    for _ in 0..<3 {
      await card.settle()
      await card.passes()
    }
    let isOn = card.isOn("Allow Once")
    let missing = Set(1...LongCard.count).subtracting(read).sorted()
    if isPhone { try await card.turn(to: .portrait) }
    #expect(isLaidOutAnew && isOn, "Allow Once is off at the end")
    #expect(missing.isEmpty, "Allow Once is on, and these lines were never on the screen: \(missing)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change, .questions], KeyboardPlace.allCases)
  func theLineBeingTypedStaysInSightWhenTheCardIsLaidOutAnew(
    _ kind: LongCard, _ place: KeyboardPlace
  ) async throws {
    let card = try await ShownCard.long(kind)
    let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    try card.scrollToTheEnd()
    await card.rests()
    let field = try #require(card.fields.last)
    let keyboard = try await card.takesTheKeyboard(field, place)
    defer { withExtendedLifetime(keyboard) {} }
    field.insertText("Use make instead, and leave the second step out.")
    await card.rests()
    let isInSightAtFirst = card.showsTheTypedLine(of: field)
    #expect(isInSightAtFirst, "with the keyboard, the field at \(field.frameInWindow): \(card.places)")
    for isBack in [false, true] {
      if isPhone {
        try await card.turn(to: isBack ? .portrait : .landscapeRight)
      } else {
        try await card.showsTheListOfTabs(isBack)
      }
      await card.rests()
      let isInSight = card.showsTheTypedLine(of: field)
      #expect(isInSight, "back: \(isBack), the field at \(field.frameInWindow): \(card.places)")
      #expect(field.isFirstResponder)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: KeyboardPlace.allCases)
  func aPlanKeepsItsLineWhileItsFieldHasTheKeyboard(_ place: KeyboardPlace) async throws {
    let card = try await ShownCard.long(.plan)
    try card.scroll(toPart: 0.5)
    await card.rests()
    let field = try #require(card.fields.last)
    var keyboard: ScreenKeyboard?
    defer { withExtendedLifetime(keyboard) {} }
    try await card.keepsItsLine("the keyboard comes") { keyboard = try await card.takesTheKeyboard(field, place) }
    try await card.keepsItsLine("words are typed") { field.insertText("Leave the second step out.") }
    if UIDevice.current.userInterfaceIdiom == .phone {
      try await card.keepsItsLine("to its side") { try await card.turn(to: .landscapeRight) }
      try await card.keepsItsLine("upright") { try await card.turn(to: .portrait) }
    }
    try await card.keepsItsLine("another text size") { card.use(.extraExtraExtraLarge) }
  }

  /// Shift-Tab takes the keyboard from the message box into the field while the card stands at its first line.
  @Test(
    .timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: [LongCard.command, .change],
    [false, true])
  func aFieldThatGetsTheKeyboardOutOfSightLeavesTheCardAtItsLine(_ kind: LongCard, _ wasRead: Bool) async throws {
    let card = try await ShownCard.long(kind)
    if wasRead {
      try await card.readsDown()
      try card.scrollToTheTop()
      await card.rests()
    }
    let box = try await card.chat.box()
    let keyboard = try await card.takesTheKeyboard(box, .away)
    defer { withExtendedLifetime(keyboard) {} }
    let field = try #require(card.fields.last)
    try await card.keepsItsLine("Shift-Tab") {
      try KeyPresses.press(.tab, holding: .shift, in: card.app.window.window)
      try #require(await card.app.window.becomes { field.isFirstResponder }, "the field has no keyboard")
    }
    let (height, words) = (field.bounds.height, "between green and blue ")
    var typed = ""
    try await card.keepsItsLine("typing until the field grows") {
      for _ in 0..<20 where field.bounds.height <= height {
        field.insertText(words)
        typed += words
        _ = await card.app.window.becomes(within: 0.3) { field.bounds.height > height }
      }
    }
    try #require(field.bounds.height > height, "the field stays one line high")
    #expect(card.allowing?.refusalWords == typed, "what was typed isn't in the field")
    for _ in 0..<150 where !card.isAtItsEnd {
      try card.scroll(by: card.seen().height * 0.8)
      await card.rests()
    }
    let grown = field.bounds.height
    for _ in 0..<20 where field.bounds.height <= grown {
      field.insertText(words)
      _ = await card.app.window.becomes(within: 0.3) { field.bounds.height > grown }
    }
    await card.rests()
    #expect(card.showsTheTypedLine(of: field), "at the end the line being typed isn't in sight: \(card.places)")
  }

  @Test(
    .timeLimit(.minutes(2)), .enabled("an iPad") { await isPad() }, arguments: [LongCard.command, .change],
    [UIKeyboardHIDUsage.keyboardEnd, .keyboardPageDown])
  func aKeyTakesTheCardPastNoLineThatWasNeverOnTheScreen(_ kind: LongCard, _ key: UIKeyboardHIDUsage) async throws {
    let card = try await ShownCard.long(kind)
    var read = try await card.linesReadBeforeTheKeyboard()
    let field = try #require(card.fields.last)
    let keyboard = try await card.takesTheKeyboard(field, .away)
    defer { withExtendedLifetime(keyboard) {} }
    try card.scrollToTheTop()
    await card.rests()
    await card.settle()
    read.formUnion(try card.linesInSight().whole)
    try #require(read.contains(1) && !read.contains(LongCard.count), "\(read.sorted()), \(card.places)")
    var presses = 0
    while !card.isAtItsEnd, presses < 40 {
      presses += 1
      let top = try card.offset()
      try KeyPresses.press(key, in: card.app.window.window)
      _ = await card.app.window.becomes(within: 1) { (try? card.offset()) != top }
      await card.rests()
      let sight = try card.linesInSight()
      let unread = (1...LongCard.count).first { !read.contains($0) } ?? LongCard.count
      #expect(
        sight.first <= unread, "press \(presses): line \(unread) was never on the screen, \(sight.first) is first")
      #expect(try card.offset() > top, "press \(presses) doesn't move the card")
      read.formUnion(sight.whole)
      for _ in 0..<2 {
        await card.settle()
        await card.passes()
      }
      let missing = Set(1...LongCard.count).subtracting(read).sorted()
      #expect(!card.isOn("Allow Once") || missing.isEmpty, "Allow Once is on, never on the screen: \(missing)")
    }
    #expect(card.isAtItsEnd && card.isOn("Allow Once"), "\(presses) presses, \(card.allowPlaces)")
  }

  /// Why a finger can reach the field only past every line.
  @Test(.timeLimit(.minutes(2)), arguments: [LongCard.command, .change])
  func theFieldAndTheButtonsStandBelowTheLastLineAtEveryTextSize(_ kind: LongCard) async throws {
    let card = try await ShownCard.long(kind)
    for size in DynamicTypeSize.allCases.map(UIContentSizeCategory.init) {
      card.use(size)
      await card.rests()
      let texts = AccessibilityClient.elements(in: card.app.window.window).filter {
        ($0.accessibilityLabel ?? "").contains(#/step \d+ |Folder, as Claude|File, /#)
      }
      let end = try #require(texts.map(\.accessibilityFrame.maxY).max())
      try #require(texts.count >= LongCard.count)
      let field = try #require(card.fields.last).frameInWindow
      let buttons = try ["Don't Allow", "Allow Once"].map { try #require(card.frame($0)) }
      #expect(field.minY >= end, "\(size.rawValue): the field begins at \(field.minY), the last words end at \(end)")
      #expect(buttons.allSatisfy { $0.minY >= field.maxY }, "\(size.rawValue): \(buttons), the field at \(field)")
    }
  }
}

extension DrawnTexts {
  /// The pieces of a line of 5,000 characters, but for its last one.
  fileprivate var long: [Drawn] { all.filter { $0.characters > 250 } }
}

extension ShownCard {
  var fields: [UITextView] { app.window.window.all(UITextView.self).filter { !($0 is ComposeTextView) } }

  /// The lines that are whole on the screen, with nothing over them, before and after the card stood still.
  func linesReadBeforeTheKeyboard() async throws -> Set<Int> {
    let scroll = try #require(scrolling)
    let isInTheOpen = { [window = app.window.window] in
      !Presentations.cover(scroll) && window.all(UITextView.self).allSatisfy { !$0.isFirstResponder }
    }
    try #require(isInTheOpen(), "something is over the card")
    let before = try linesInSight().whole
    await rests()
    try #require(isInTheOpen(), "something came over the card")
    return before.intersection(try linesInSight().whole)
  }

  func showsTheTypedLine(of field: UITextView) -> Bool {
    guard let end = field.selectedTextRange?.end, let seen = try? seen() else { return false }
    let caret = field.convert(field.caretRect(for: end), to: nil)
    return caret.minY >= seen.minY - 1 && caret.maxY <= seen.maxY + 1
  }

  /// The first character of the first row that is in sight.
  fileprivate func firstCharacter(_ drawn: DrawnTexts, _ starts: [Int]) throws -> Int {
    let seen = try seen()
    for (piece, start) in zip(drawn.long, starts) {
      for (row, first) in zip(piece.rows, piece.firsts) where drawn.inWindow(row).maxY > seen.minY + 2 {
        return start + first
      }
    }
    return starts.last ?? 0
  }
}
