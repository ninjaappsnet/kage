import Foundation
import SupacodeSettingsShared

extension AgentPresenceFeature.State {
  /// The descriptions of the subagents under the Claude session on each surface. A surface whose session Kage can't
  /// tell about is left out.
  var subagentsBySurface: [UUID: [String?]] {
    var result: [UUID: [String?]] = [:]
    for (key, record) in records where key.agent == .claude {
      result[key.surfaceID] = record.subagents?.descriptions
    }
    return result
  }

  /// Claude Code says `idle` and `done` only while no subagent runs, so only then Kage knows all of them.
  static func subagents(
    after state: ProgramStatusReport.State, of existing: AgentPresenceFeature.PresenceRecord?
  ) -> ClaudeSubagents? {
    switch state {
    case .idle, .done: ClaudeSubagents()
    case .working, .blocked, .error, .clear: existing?.subagents
    }
  }

  mutating func hear(ofSubagent report: ProgramStatusReport, onSurface surfaceID: UUID) {
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surfaceID)
    guard let record = records[key], case .programStatus(let session) = record.source, record.subagents != nil else {
      return
    }
    guard report.state == .working else {
      records[key]?.subagents?.ended(report.id)
      return
    }
    guard report.agent == .claude, session != .idle, session != .done else { return }
    records[key]?.subagents?.works(report.id, description: report.title)
  }

  /// A prompt ends the session. Its error stays, but nothing runs under it any more.
  mutating func endSubagentsOfAFailedSession(onSurface surfaceID: UUID) {
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surfaceID)
    guard case .programStatus(.error) = records[key]?.source else { return }
    records[key]?.subagents = nil
  }

  /// Reports may have got lost, so Kage can't tell until the session is next idle or done.
  mutating func loseTrackOfSubagents(onSurface surfaceID: UUID) {
    records[AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surfaceID)]?.subagents = nil
  }
}
