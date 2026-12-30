import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A made-up home with a plan's file in it, and a record of every place Kage asks macOS for.
nonisolated struct ClaudePlanFileSample: Sendable {
  static let version = "2.1.358"

  let made: ClaudeChangeProject
  let asked = LockIsolated<[String]>([])
  let folder: String
  let path: String

  init(_ text: String = ClaudePlanSamples.text) throws {
    made = try ClaudeChangeProject()
    folder = try made.scratch.makeDirectory("home/.claude/plans")
    path = folder + "/made-up.md"
    try put(text)
  }

  var calls: MacGuardedPlaces.Calls {
    let calls = MacGuardedPlaces.Calls.live(home: made.home, users: made.scratch.path)
    return MacGuardedPlaces.Calls(
      look: { [asked] path in
        asked.withValue { $0.append(path) }
        return calls.look(path)
      },
      target: { [asked] path in
        asked.withValue { $0.append(path) }
        return calls.target(path)
      },
      home: calls.home, users: calls.users)
  }

  var read: ClaudePlanApprovalAccess.Read { ClaudePlanApprovalAccess.reading(with: calls) }

  func access(_ version: String? = version) throws -> ClaudePlanApprovalAccess {
    try #require(read(ClaudePlanSamples.plan, path, version))
  }

  func put(_ text: String) throws { try Data(text.utf8).write(to: URL(filePath: path)) }

  func remove() { made.remove() }
}

/// A Kage whose switches, choice and tried versions a test sets while it runs.
@MainActor
final class ApprovingKage {
  var sendsPlansBack = true
  var mode: ClaudeModeAfterPlan?
  var tried: Set<String> = []
  private(set) lazy var requests = ClaudeRequests(
    isOn: { true }, allowsCommands: { true }, allowsChanges: { true }, sendsPlansBack: { self.sendsPlansBack },
    modeAfterApproval: { self.mode }, isTried: { self.tried.contains($0) })

  init(_ mode: ClaudeModeAfterPlan? = .auto, tried: Set<String> = []) { (self.mode, self.tried) = (mode, tried) }

  nonisolated deinit {}

  func ask(
    _ access: ClaudePlanApprovalAccess?, tab: UUID = ClaudeQuestionSamples.tab, from hook: FakeHookConnection
  ) throws -> UUID {
    let id = UUID()
    try #require(requests.ask(id: id, tab: tab, plan: ClaudePlanSamples.plan, access: access, from: hook.connection))
    return id
  }

  func answer(_ answer: ClaudeRequestAnswer) -> ClaudeAnswerReply {
    requests.answer(answer, tab: ClaudeQuestionSamples.tab)
  }

  var listed: [ClaudePlanApproval?] {
    requests.list(tab: ClaudeQuestionSamples.tab, withPlans: true, withApprovals: true).map { $0.plan?.approval }
  }
}

nonisolated extension ClaudeRequestAnswer {
  static func approve(_ request: UUID, _ mode: ClaudeModeAfterPlan = .auto, tap: UUID = UUID()) -> Self {
    ClaudeRequestAnswer(request: request, tap: tap, approvingWith: mode)
  }

  static func sendBack(_ request: UUID) -> Self {
    ClaudeRequestAnswer(request: request, tap: UUID(), decision: ClaudePlanSamples.sentBack)
  }
}
