import Foundation
import SupacodeSettingsShared

/// What each tab's Claude says it waits for, in its own words (OSC 7501), for prompts no hook covers.
@MainActor
final class ClaudeWaits {
  static let shared = ClaudeWaits()
  /// A hook needs a moment to bring its question; until then nothing is said about one.
  static let headStartOfTheHook: Duration = .seconds(1)

  private struct Wait {
    var waiting: ClaudeWaiting
    var since: ContinuousClock.Instant
  }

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

  func waiting(tab: UUID, hasRequest: Bool) -> ClaudeWaiting? {
    guard let wait = waits[tab] else { return nil }
    if wait.waiting.kind == .question, hasRequest || now() - wait.since < Self.headStartOfTheHook { return nil }
    return wait.waiting
  }
}
