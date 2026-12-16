/// What the typing controls under a session show.
struct TypingContent: Equatable, Sendable {
  enum Lock: Equatable, Sendable {
    case locked
    case asking
    case unlocked
  }

  var lock = Lock.locked
  /// What is typed now reaches the session.
  var isReady = false
  /// Why typing is off, or why it doesn't reach the session.
  var reason: String?
}

/// What the typing controls ask for.
@MainActor
struct TypingActions {
  var unlock: () -> Void
  var lock: () -> Void
  /// Returns whether the input was handed to the session. Text that was dropped stays in the compose bar.
  var input: (TypingInput) -> Bool
  /// Something is now presented over the session, or no longer.
  var coverChanged: (Bool) -> Void
  /// For when the photo picker opens: what it returns sends the photos to the session on screen at that moment.
  var pickPhotos: () -> ([ChosenImage]) -> Void

  /// Empties the draft only when it was sent.
  func send(_ draft: inout String, pressesReturn: Bool) {
    guard !draft.isEmpty, input(.paste(draft, pressesReturn: pressesReturn)) else { return }
    draft = ""
  }
}
