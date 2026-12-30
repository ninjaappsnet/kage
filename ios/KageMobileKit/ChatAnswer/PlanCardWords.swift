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
  static let tooLarge = "Too long to send. Shorten the text."
  static let controlCharacters = "Can't be sent: the text holds control characters."

  static var tooLong: String {
    let most = ClaudeChoice.longestOwn.formatted(.number.locale(Locale(identifier: "en_US")))
    return "Too long to send: at most \(most) characters."
  }

  /// Why the words on the card can't go to Claude. Without a word there is nothing to say.
  static func objection(to card: ChatAnswerState.Card) -> String? {
    guard card.hasRefusalWords else { return nil }
    guard ClaudeChoice.isSayable(card.refusalWords) else {
      return card.refusalWords.count > ClaudeChoice.longestOwn ? tooLong : controlCharacters
    }
    return fitInOneQuery(card.refusalWords) ? nil : tooLarge
  }

  /// The Mac's gate hands an answer to Kage in one query, whose size has a limit: 4,000 characters can be too much.
  static func fitInOneQuery(_ words: String) -> Bool {
    let answer = ClaudeRequestAnswer(request: UUID(), tap: UUID(), decision: .deny(words: words))
    guard let line = try? JSONEncoder().encode(answer), let json = String(data: line, encoding: .utf8),
      let query = try? JSONSerialization.data(withJSONObject: [
        "query": ClaudeRequestQuery.answer.rawValue, "surfaceID": UUID().uuidString, "answer": json,
      ])
    else { return false }
    return query.count <= ClaudeRequestQuery.mostBytes
  }

  /// What an open card says of the tap on it.
  static func status(_ tap: ChatAnswerState.Tap) -> String {
    if let mode = tap.answer.mode { return PlanApprovalWords.status(tap.says, with: mode) }
    return tap.says == .sent ? sent : tap.says.words
  }

  /// What the foot of a card says that Claude no longer asks.
  static func ending(after tap: ChatAnswerState.Tap?, on card: ChatAnswerState.Card) -> String {
    switch tap?.says {
    case nil where card.hasRefusalWords, .notSent where card.hasRefusalWords, .otherMode where card.hasRefusalWords:
      return unsent
    default: break
    }
    guard let tap else { return ChatAnswerWords.ending(after: nil, on: card.request) }
    if let mode = tap.answer.mode { return PlanApprovalWords.ending(after: tap.says, with: mode) }
    return tap.says == .sent ? sent : ChatAnswerWords.ending(after: tap, on: card.request)
  }
}
