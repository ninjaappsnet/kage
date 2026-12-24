import Foundation

/// What the card of a plan says around it.
enum PlanCardWords {
  static let title = "Claude has a plan and waits for your answer"
  static let field = "Tell Claude what to change"
  static let button = "Send Back"
  static let approving = "To approve the plan, use the terminal: that also decides what Claude may do without asking."
  static let sent = "Sent to Claude. It goes on with your words."
  static let unsent = "No longer open. Nothing was sent. Your words are still here to copy."
  static let copy = "Copy"
  static let copied = "Copied"
  static let controlCharacters = "Can't be sent: the text holds control characters."

  static var tooLong: String {
    let most = ClaudeChoice.longestOwn.formatted(.number.locale(Locale(identifier: "en_US")))
    return "Too long to send: at most \(most) characters."
  }

  /// Why the words on the card can't go to Claude. Without a word there is nothing to say.
  static func objection(to card: ChatAnswerState.Card) -> String? {
    guard card.hasRefusalWords, !ClaudeChoice.isSayable(card.refusalWords) else { return nil }
    return card.refusalWords.count > ClaudeChoice.longestOwn ? tooLong : controlCharacters
  }

  /// What an open card says of the tap on it.
  static func status(_ says: ChatAnswerState.Says) -> String { says == .sent ? sent : says.words }

  /// What the foot of a card says that Claude no longer asks.
  static func ending(after tap: ChatAnswerState.Tap?, on card: ChatAnswerState.Card) -> String {
    switch tap?.says {
    case .sent: sent
    case nil where card.hasRefusalWords, .notSent where card.hasRefusalWords: unsent
    default: ChatAnswerWords.ending(after: tap, on: card.request)
    }
  }
}
