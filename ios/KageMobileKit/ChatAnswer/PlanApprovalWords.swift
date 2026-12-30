import Foundation

/// What the card of a plan says about approving it. It names what Kage asks for, never the mode Claude is in.
enum PlanApprovalWords {
  static let changed = "Nothing was approved: the plan changed. Answer in the terminal."
  static let otherMode = "Nothing was approved: the mode was changed on the Mac."
  static let nothing = "Nothing was approved."
  static let unknown = "It isn't known whether the approval arrived. Check the terminal"
  static let again = ", or send it again."
  static let modeWasChanged = "The mode was changed on the Mac. The button now names the new one."
  static let chosen = "Chosen on the Mac, in Settings, iPhone & iPad."
  static let wordsStand = "Your words go with Send Back. Clear them to approve the plan."
  /// Said in the field and by Send Back while an approval on its way, or in doubt, keeps both off.
  static let endOfThePlan = "See the end of the plan"
  static let shortEndOfThePlan = "See plan's end"

  static func button(_ mode: ClaudeModeAfterPlan) -> String {
    switch mode {
    case .alwaysAsks: "Approve · Always Ask"
    case .changesFiles: "Approve · File Changes"
    case .auto: "Approve · Auto Mode"
    }
  }

  /// What Claude may do without asking once the plan is approved.
  static func sentences(_ mode: ClaudeModeAfterPlan) -> [String] {
    switch mode {
    case .alwaysAsks:
      [
        "Claude leaves plan mode and starts. It asks before it changes a file or runs a command, except for commands "
          + "that only read and what your Claude settings on the Mac allow."
      ]
    case .changesFiles:
      [
        "Claude leaves plan mode and starts. It creates, changes, moves and deletes files in the project without "
          + "asking. For other commands it asks, in the terminal on the Mac."
      ]
    case .auto:
      [
        "Claude leaves plan mode and starts. It changes files, runs commands and pushes to the repository, its default "
          + "branch too, without asking you. Claude Code's own check can be wrong.",
        "If auto mode isn't available in that tab, Claude goes on without it and may ask you first.",
      ]
    }
  }

  static func goesAgain(_ mode: ClaudeModeAfterPlan) -> String {
    "It goes out again as you tapped it: \(button(mode))."
  }

  static let outcome = "The outcome stands below the plan's last line."

  /// Where the plan is approved, beside Open Terminal.
  static func place(_ approval: ClaudePlanApproval?) -> String {
    switch approval {
    case .offered: return "The button to approve stands below the plan's last line."
    case .untried(let version):
      let name = version.map { "Claude Code \($0)" } ?? "this Claude Code"
      return "Approve this plan in the terminal. Kage wasn't tried with \(name) for this."
    case .onlyOnTheMac, nil: return PlanCardWords.approving
    }
  }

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
    case .other: ChatAnswerWords.other + "."
    case .sending, .notSent: says.words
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
