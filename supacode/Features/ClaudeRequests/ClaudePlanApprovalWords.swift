import Foundation

/// The words in Settings about approving a plan.
nonisolated enum ClaudePlanApprovalWords {
  static let name = "Approve Claude's plans from your devices"
  private static let needsTheOther = """
    This switch needs the one above: it can be turned on only while that one is on, and turning that one off turns \
    this one off too.
    """
  static let explanation = """
    Adds a second button to a plan's card in the Kage app. One tap on it, from any of your paired devices, makes \
    Claude leave plan mode and start, in the mode chosen here, whatever mode that tab was in before the plan. The \
    button works once every line of the plan was on the screen, and only while typing is unlocked on the device. If \
    the plan's file or this choice changed after the card was drawn, nothing is approved. \(needsTheOther)
    """
  static let choice = "After an approval Claude"

  private static let howToTry = """
    To try it, run scripts/trial-claude-plan.sh from Kage's source in a terminal of your own; it asks before it starts.
    """
  private static let free =
    "Auto is offered on every version; on one that wasn't tried Claude may ask more than the button says."

  static func help(isOffered: Bool) -> String {
    isOffered
      ? "Add a button to the plans in the Kage app that lets Claude start, in the mode chosen here" : needsTheOther
  }

  static func below(_ mode: ClaudeModeAfterPlan, tried: [String], installed: String?) -> [String] {
    let versions = Set(tried).sorted { $0.compare($1, options: .numeric) == .orderedAscending }
    let missing = mode.needsATriedVersion ? whatIsMissing(from: versions, installed: installed) : nil
    return mode.explanation + [words(tried: versions), free] + [missing].compactMap(\.self)
  }

  private static func whatIsMissing(from versions: [String], installed: String?) -> String? {
    guard let installed else {
      return versions.isEmpty ? "Until a version is tried, plans are approved in the terminal." : nil
    }
    guard !versions.contains(installed) else { return nil }
    let untried =
      "The installed Claude Code \(installed) wasn't tried. Until it is, plans are approved in the terminal."
    return versions.isEmpty ? untried : "\(untried) \(howToTry)"
  }

  private static func words(tried versions: [String]) -> String {
    guard let last = versions.last else { return "Not tried on this Mac yet. \(howToTry)" }
    let rest = versions.dropLast().joined(separator: ", ")
    return "Tried on this Mac with Claude Code \(rest.isEmpty ? last : rest + " and " + last)."
  }
}

nonisolated extension ClaudeModeAfterPlan {
  var choice: String {
    switch self {
    case .alwaysAsks: "always asks"
    case .changesFiles: "changes files without asking"
    case .auto: "goes on in auto mode"
    }
  }

  var inShort: String {
    switch self {
    case .alwaysAsks: "Asks before changes and commands."
    case .changesFiles: "Changes files in the project without asking; asks for other commands."
    case .auto: "Changes files, runs commands and may push, without asking you."
    }
  }

  var explanation: [String] {
    switch self {
    case .alwaysAsks:
      [
        """
        Claude asks before it changes a file or runs a command, except for commands that only read and for what your \
        own Claude settings allow.
        """
      ]
    case .changesFiles:
      [
        """
        Claude creates, changes, moves and deletes files in the project without asking. For other commands it asks, \
        in the terminal only.
        """
      ]
    case .auto:
      [
        """
        Claude changes files, runs commands and pushes to the project's repository, its default branch too, without \
        asking you. A check by Claude Code blocks what it judges risky, but it can be wrong.
        """,
        """
        Where auto mode isn't available in a tab, Claude goes on without it. With Claude Code 2.1.358 it then went \
        on in the mode that always asks. The button on your device can't tell and still names auto.
        """,
      ]
    }
  }
}
