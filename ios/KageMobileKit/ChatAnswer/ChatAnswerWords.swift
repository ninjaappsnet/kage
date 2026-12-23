import Foundation

/// What the card says, and Claude's words with every hidden and direction character drawn as its code.
enum ChatAnswerWords {
  struct Piece: Equatable, Sendable {
    var text: String
    var isHidden = false
  }

  static let closed = "No longer open. Nothing was sent."
  static let refused = "This answer doesn't fit the question. Nothing was sent."
  static let unknown = "It isn't known whether the answer arrived."
  static let sent = "Sent to Claude"
  static let other = "Another answer was sent first"
  static let sending = "Sending…"
  static let gone = "Claude no longer asks this."

  /// Characters that draw nothing, or that change the direction of what follows, each as its code wherever it stands,
  /// also inside an emoji.
  static func visible(_ text: String) -> [Piece] {
    var pieces: [Piece] = []
    for scalar in text.unicodeScalars {
      if isHidden(scalar) {
        pieces.append(Piece(text: code(scalar), isHidden: true))
      } else if let last = pieces.last, !last.isHidden {
        pieces[pieces.count - 1].text.unicodeScalars.append(scalar)
      } else {
        pieces.append(Piece(text: String(scalar)))
      }
    }
    return pieces
  }

  static func plain(_ text: String) -> String { visible(text).map(\.text).joined() }

  private static let invisibleLetters: Set<UInt32> = [0x115F, 0x1160, 0x3164, 0xFFA0, 0x034F, 0x2800, 0xFFFC]

  /// By the scalar alone: a line break draws a break, a plain space draws a space.
  private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
    if scalar == "\n" { return false }
    let properties = scalar.properties
    if properties.isDefaultIgnorableCodePoint || properties.isBidiControl || invisibleLetters.contains(scalar.value) {
      return true
    }
    switch properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
      return true
    case .spaceSeparator: return scalar != " "
    default: return false
    }
  }

  private static func code(_ scalar: Unicode.Scalar) -> String {
    let digits = String(scalar.value, radix: 16, uppercase: true)
    return "⟨U+" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits + "⟩"
  }
}

extension ChatAnswerWords {
  /// What the foot of a card says that Claude no longer asks: what became of the tap on it, if there was one.
  static func ending(after tap: ChatAnswerState.Tap?) -> String {
    switch tap?.says {
    case nil: gone
    case .sent: (tap?.answer.decision.map { ChatAllowWords.button($0) + " sent" } ?? "Sent") + " to Claude."
    case .unknown: unknown + " " + gone
    case .notSent: "Not sent. " + gone
    case .other: other + ". " + gone
    case .sending: sending + " " + gone
    }
  }
}

extension ChatAnswerState.Says {
  var words: String {
    switch self {
    case .sending: ChatAnswerWords.sending
    case .sent: ChatAnswerWords.sent
    case .other: ChatAnswerWords.other
    case .notSent(let reason): reason
    case .unknown: ChatAnswerWords.unknown
    }
  }

  /// Refusals the gate sends after it asked Kage: Kage may have handed the answer over.
  private static let mayHaveArrived = [DeviceGateRefusal.failed.message, DeviceGateRefusal.kageUnreadable.message]

  /// What the Mac's reply says about one tap. After a resend only Kage's own word is known: the first try may have
  /// been handed over, and Kage may have quit since.
  init(_ result: Result<KageSSHOutput, any Error>, tries: Int) {
    let first = Self(result)
    switch first {
    case .notSent(ChatAnswerWords.refused), .sent, .other, .unknown, .sending: self = first
    case .notSent: self = tries > 1 ? .unknown : first
    }
  }

  private init(_ result: Result<KageSSHOutput, any Error>) {
    switch result {
    case .success(let output) where output.exitStatus == 0:
      self =
        switch try? DeviceClaudeRequestsWire.reply(output.output) {
        case .sent: .sent
        case .other: .other
        case .closed: .notSent(ChatAnswerWords.closed)
        case .refused: .notSent(ChatAnswerWords.refused)
        case nil: .unknown
        }
    case .success(let output):
      let reason = String(bytes: output.errors, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      self = reason.isEmpty || Self.mayHaveArrived.contains(reason) ? .unknown : .notSent(reason)
    case .failure(let problem as TypingActionProblem) where problem != .interrupted:
      self = .notSent(problem.errorDescription ?? ChatAnswerWords.unknown)
    case .failure:
      self = .unknown
    }
  }
}

extension ClaudeWaiting.Kind {
  var words: String {
    switch self {
    case .question: "Claude asks a question in the terminal."
    case .permission: "Claude asks for permission in the terminal."
    case .other: "Claude waits for you in the terminal."
    }
  }
}
