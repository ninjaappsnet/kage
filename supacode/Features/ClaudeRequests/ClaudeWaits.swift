import Foundation
import SupacodeSettingsShared

/// What each tab's Claude says it waits for, in its own words (OSC 7501), for prompts no hook covers.
@MainActor
final class ClaudeWaits {
  static let shared = ClaudeWaits()
  /// A hook needs a moment to bring its question; until then nothing is said about one.
  static let headStartOfTheHook: Duration = .seconds(1)

  /// Whether the list goes to an app that shows commands, changes or plans, while devices may answer them, and has one.
  enum ListedPermissions {
    case notAsked
    case missing
    case listed
  }

  /// Every report is another wait, one in the same words too, so that a note never outlives its prompt.
  private struct Wait {
    let id = UUID()
    var waiting: ClaudeWaiting
    var since: ContinuousClock.Instant
  }

  /// How Claude Code's words for a permission begin, by the tool it asks for. For a plan they are all it says.
  private static let words = ["Write": "approve Write:", "Edit": "approve Update:"]
  private static let wordsForAPlan = "approve plan"

  private let now: () -> ContinuousClock.Instant
  private var waits: [UUID: Wait] = [:]

  init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
    self.now = now
  }

  nonisolated deinit {}

  func report(_ report: ProgramStatusReport, tab: UUID) {
    guard report.isRoot else { return }
    guard report.state == .blocked, report.agent == .claude else {
      waits[tab] = nil
      return
    }
    let kind: ClaudeWaiting.Kind =
      switch report.kind {
      case .question: .question
      case .permission: .permission
      case .auth, nil: .other
      }
    waits[tab] = Wait(waiting: ClaudeWaiting(kind: kind, words: report.message), since: now())
  }

  func promptReturned(tab: UUID) { waits[tab] = nil }

  func openWait(tab: UUID) -> UUID? { waits[tab]?.id }

  /// Counts only while the wait the hook was told of is still the open one, and is for the hook's tool.
  func note(_ reason: ClaudeWaiting.Reason, tab: UUID, wait: UUID, tool: String) {
    guard let open = waits[tab], open.id == wait, open.waiting.kind == .permission, let words = open.waiting.words,
      Self.words[tool].map(words.hasPrefix) ?? (tool == ClaudePlan.toolName && words == Self.wordsForAPlan)
    else { return }
    waits[tab]?.waiting.reason = reason
  }

  func waiting(
    tab: UUID, hasRequest: Bool, permissions: ListedPermissions = .notAsked,
    telling reasons: Set<ClaudeWaiting.Reason> = []
  ) -> ClaudeWaiting? {
    guard var wait = waits[tab] else { return nil }
    if let reason = wait.waiting.reason, !reasons.contains(reason) { wait.waiting.reason = nil }
    let isExpected = now() - wait.since < Self.headStartOfTheHook
    return switch (wait.waiting.kind, permissions) {
    case (.question, _): hasRequest || isExpected ? nil : wait.waiting
    case (.permission, .listed): nil
    case (.permission, .missing): isExpected ? nil : wait.waiting
    default: wait.waiting
    }
  }
}
