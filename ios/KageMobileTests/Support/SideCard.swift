import Testing
import UIKit

@testable import KageMobileKit

/// The cards of Claude with a field of their own, and what sends its words.
nonisolated enum FieldCard: String, CaseIterable {
  case question
  case firstOfThree
  case lastOfThree
  case command
  case change
  case plan

  static let lastFields = allCases.filter { $0 != .firstOfThree }

  @MainActor var request: ClaudeRequest {
    switch self {
    case .question: AnswerSamples.request(1, AnswerSamples.colour)
    case .firstOfThree, .lastOfThree:
      AnswerSamples.request(1, AnswerSamples.colour, AnswerSamples.fruit, AnswerSamples.colour)
    case .command: AllowSamples.request(1)
    case .change: ChangeSamples.request(1)
    case .plan: PlanSamples.request(1, PlanSamples.long)
    }
  }

  var isDecided: Bool { self == .command || self == .change }
}

/// One card's field, while a phone is on its side or upright.
@MainActor
struct FieldOnACard {
  static let sentence = "Leave the second step out."
  static let longest = String(repeating: "Leave the second step out. ", count: 149).prefix(4_000)

  let card: ShownCard
  let kind: FieldCard
  let field: UITextView
  let keyboard: ScreenKeyboard

  static func shown(
    _ kind: FieldCard, _ size: UIContentSizeCategory = .large, saying said: SaidAboveTheBox = .nothing
  ) async throws -> ShownCard {
    let card = try await ShownCard.chat(saying: said, size)
    try await card.list([kind.request])
    try #require(await card.app.window.becomes { card.allowing?.view != nil }, "\(card.places)")
    return card
  }

  /// A finger brings the field into sight, and a tap gives it the keyboard.
  static func typing(
    on card: ShownCard, _ kind: FieldCard, _ place: KeyboardPlace = .onTheScreen
  ) async throws -> FieldOnACard {
    _ = try await card.ownWords()
    if kind != .plan { try await card.readsDown() }
    let fields = card.app.window.window.all(UITextView.self).filter { !($0 is ComposeTextView) }
      .sorted { $0.frameInWindow.minY < $1.frameInWindow.minY }
    let field = try #require(kind == .firstOfThree ? fields.first : fields.last)
    if kind != .plan {
      let away = try field.frameInWindow.midY - card.seen().midY
      try await card.withAFinger {
        try card.scroll(by: away)
        await card.frames(3)
      }
      await card.rests()
    }
    let keyboard = try await card.takesTheKeyboard(field, place)
    return FieldOnACard(card: card, kind: kind, field: field, keyboard: keyboard)
  }

  func write(_ words: String) async throws {
    field.selectAll(nil)
    if words.isEmpty { field.deleteBackward() } else { field.insertText(words) }
    try #require(await card.app.window.becomes { said == words }, "the card holds \(said.count) letters")
    await card.rests()
  }

  /// As the Return key of the keyboard on the screen does it: UIKit asks the field first.
  func tapsReturn() throws {
    let place = field.selectedRange
    let isTaken = field.delegate?.textView?(field, shouldChangeTextIn: place, replacementText: "\n") != false
    try #require(isTaken, "the field takes no line")
    field.insertText("\n")
  }

  var said: String {
    guard let shown = card.allowing else { return "" }
    if shown.request.isDecided { return shown.refusalWords }
    return (kind == .firstOfThree ? shown.picks.first : shown.picks.last)?.own ?? ""
  }

  var button: String {
    switch kind {
    case .question, .firstOfThree, .lastOfThree: "Send to Claude"
    case .command, .change: ChatAllowWords.button(card.allowing?.refusal ?? .deny(words: nil))
    case .plan: PlanCardWords.button
    }
  }

  /// The line with the cursor, where it is on the screen. The cursor is drawn a little taller than its line.
  var typedLine: CGRect? {
    guard let end = field.selectedTextRange?.end, let line = field.font?.lineHeight else { return nil }
    let cursor = field.convert(field.caretRect(for: end), to: nil)
    return cursor.insetBy(dx: 0, dy: max(cursor.height - line, 0) / 2)
  }

  var isTypedLineWhole: Bool {
    typedLine.map { isWhole($0, in: [field] + field.scrollViewsAround, within: 2) } == true
  }

  var isFieldWhole: Bool { isWhole(field.frameInWindow, in: field.scrollViewsAround) }

  func isWhole(_ label: String) -> Bool {
    card.reader.element(label).map { isWhole($0.accessibilityFrame, in: $0.scrollViewsAround) } == true
  }

  /// Between the title bar and the keyboard, and no scroll view cuts anything of it.
  private func isWhole(_ place: CGRect, in scrolls: [UIScrollView], within slack: CGFloat = 1) -> Bool {
    guard let top = try? card.barBottom(), place.height > 0 else { return false }
    let bottom = keyboard.isUp ? keyboard.top : card.app.window.window.bounds.height
    let shown = scrolls.reduce(place) { $0.intersection($1.shown) }
    return place.minY >= top - 1 && place.maxY <= bottom + 1 && shown.height >= place.height - slack
  }

  func isThere(_ part: String) -> Bool { card.reader.labels.contains { $0.contains(part) } }

  var places: String {
    let upDown = { (place: CGRect?) in place.map { "\(Int($0.minY)) to \(Int($0.maxY))" } ?? "nowhere" }
    let labels = [button, "Allow Once", "Message"].map { "\($0) \(upDown(card.frame($0)))" }
    return "line \(upDown(typedLine)), field \(upDown(field.frameInWindow)), \(labels.joined(separator: ", ")), "
      + "keyboard \(keyboard.isUp) from \(keyboard.top); \(card.places)"
  }
}
