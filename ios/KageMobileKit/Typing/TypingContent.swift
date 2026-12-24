/// What the typing controls under a session show.
struct TypingContent: Equatable, Sendable {
  enum Lock: Equatable, Sendable {
    case locked
    case asking
    case unlocked
  }

  /// Typing leaves this Mac alone until the user does something.
  enum Rest: Equatable, Sendable {
    /// After a connection that dropped or a session that ended.
    case paused
    /// The Mac takes no input from this device.
    case refused
  }

  var lock = Lock.locked
  var rest: Rest?
  /// What is typed now reaches the session.
  var isReady = false
  /// Why typing is off, or why it doesn't reach the session.
  var reason: String?
  /// Why the last text wasn't typed. It is still where it came from.
  var inputProblem: String?

  /// What is typed goes to the session, or will as soon as it is open and its screen is live.
  var isOn: Bool { lock == .unlocked && rest == nil }
}

/// One press or tap. What it writes goes to the session it was made for, and nowhere once typing was locked since.
@MainActor
struct TypingPress {
  static let nowhere = TypingPress { _, _ in false }

  /// Returns whether the input was handed to the session. A repeat comes from a key that is still held.
  var write: (_ input: TypingInput, _ isRepeat: Bool) -> Bool
}

/// What the typing controls ask for.
@MainActor
struct TypingActions {
  /// Unlock, Resume and Try Again.
  var begin: () -> Void
  var lock: () -> Void
  var press: () -> TypingPress
  /// Something is now presented over the session, or no longer.
  var coverChanged: (Bool) -> Void
  /// For when the photo picker opens: what it returns sends the photos to the session on screen at that moment.
  var pickPhotos: () -> ([ChosenImage]) -> Void

  /// Returns whether the input was handed to the session. Text that was dropped stays in the compose bar.
  func input(_ input: TypingInput) -> Bool { press().write(input, false) }

  /// Empties the draft only when it was sent.
  func send(_ draft: inout String, pressesReturn: Bool) {
    guard !draft.isEmpty, input(.paste(draft, pressesReturn: pressesReturn)) else { return }
    draft = ""
  }
}
