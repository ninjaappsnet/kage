import Foundation

/// What the card of a plan says about approving it. It names what Kage asks for, never the mode Claude is in.
enum PlanApprovalWords {
  static let changed = "Nothing was approved: the plan changed. Answer in the terminal."
  static let otherMode = "Nothing was approved: the mode was changed on the Mac."
  static let nothing = "Nothing was approved."
  static let unknown = "It isn't known whether the approval arrived. Check the terminal"
  static let again = ", or send it again below the plan's last line."

  static func sent(_ mode: ClaudeModeAfterPlan) -> String {
    switch mode {
    case .alwaysAsks: "Sent to Claude. Kage asked it to always ask."
    case .changesFiles: "Sent to Claude. Kage asked it to change files without asking."
    case .auto: "Sent to Claude. Kage asked it to go on in auto mode."
    }
  }

  /// What an open card says of an approval.
  static func status(_ says: ChatAnswerState.Says, with mode: ClaudeModeAfterPlan) -> String {
    switch says {
    case .sent: sent(mode)
    case .changed: changed
    case .otherMode: otherMode
    case .notSent(ChatAnswerWords.refused): nothing
    case .unknown: unknown + again
    case .sending, .other, .notSent: says.words
    }
  }

  /// What the foot of a card says that Claude no longer asks.
  static func ending(after says: ChatAnswerState.Says, with mode: ClaudeModeAfterPlan) -> String {
    switch says {
    case .sent, .changed, .otherMode, .sending: status(says, with: mode)
    case .unknown: unknown + "."
    case .notSent: nothing + " " + ChatAnswerWords.gone
    case .other: ChatAnswerWords.other + ". " + ChatAnswerWords.gone
    }
  }
}
