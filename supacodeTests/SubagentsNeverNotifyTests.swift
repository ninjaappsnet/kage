import DependenciesTestSupport
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// The Mac's notifications and badges are the same with subagents' reports as without them.
@MainActor
struct SubagentsNeverNotifyTests {
  private struct Heard: Equatable {
    var apple: [DevicePushMessage]
    var waiting: [String]
    var notifications: [String]
    var unseen: Int
    var activity: AgentPresenceFeature.Activity?
    var badges: Set<SkillAgent>
  }

  private nonisolated static let turn: [ProgramStatusReport] = [
    .claude(.idle), .claude(.working), .question, .claude(.working), .permission, .claude(.working),
    .claude(.error, nil, "API Error: Connection refused"), .claude(.working), .claude(.done),
  ]

  private static let subagents: [ProgramStatusReport] = [
    .subagent("a", "walk the walls"), .subagent("b", nil),
    ProgramStatusReport(state: .blocked, id: "a", kind: .question, app: "claude-code", message: "Which?"),
    ProgramStatusReport(state: .error, id: "a", app: "claude-code", message: "broken"),
    ProgramStatusReport(state: .done, id: "b", app: "claude-code", message: "finished"),
    .subagentCleared("a"), .subagentCleared("b"),
  ]

  private func hear(_ reports: [ProgramStatusReport]) async throws -> Heard {
    let events = try PushEventTests()
    var kage = SubagentKage()
    for report in reports {
      await events.say(report)
      kage.hear(report)
    }
    await events.bench.pass(5)
    return Heard(
      apple: try events.said().map { DevicePushMessage(kind: $0.kind, tab: Self.tab, title: $0.title, text: $0.text) },
      waiting: events.bench.saved.map { "\($0)" }, notifications: events.host.notifications.map(\.body),
      unseen: events.host.totalUnseenNotificationCount, activity: kage.activity,
      badges: kage.state.agents(forSurface: kage.surface, badgesEnabled: true))
  }

  private static let tab = UUID()

  @Test(.dependencies, arguments: turn.indices)
  func whereverTheyComeInATurnNothingElseIsHeard(_ place: Int) async throws {
    let alone = try await hear(Self.turn)
    #expect(alone.apple.map(\.kind) == [.question, .permission, .failed, .finished])
    var reports = Self.turn
    reports.insert(contentsOf: Self.subagents, at: place + 1)
    let together = try await hear(reports)
    #expect(together == alone)
  }

  @Test(.dependencies) func aloneTheyAreHeardNowhere() async throws {
    let heard = try await hear(Self.subagents)
    #expect(heard == Heard(apple: [], waiting: [], notifications: [], unseen: 0, activity: nil, badges: []))
  }
}
