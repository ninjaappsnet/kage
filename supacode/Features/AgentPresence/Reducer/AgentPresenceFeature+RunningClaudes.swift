import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

extension AgentPresenceFeature {
  static func lookForRunningClaudes() -> Effect<Action> {
    @Dependency(\.continuousClock) var clock
    @Dependency(\.runningClaudes) var runningClaudes
    return .run { send in
      for await _ in clock.timer(interval: RunningClaudesClient.interval) {
        await send(.runningClaudesFound(await runningClaudes.find()))
      }
    }
  }
}

extension AgentPresenceFeature.State {
  /// Adds the Claudes that never reported. One that reports is left to its reports. Returns the changed surfaces.
  mutating func take(_ claudes: [RunningClaude]) -> Set<UUID> {
    var changed: Set<UUID> = []
    for claude in claudes {
      let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: claude.surfaceID)
      let source = AgentPresenceFeature.Source.process(claude.status)
      if let known = records[key] {
        guard case .process = known.source, known.source != source || known.pids != [claude.pid] else { continue }
      }
      records[key] = AgentPresenceFeature.PresenceRecord(
        activity: AgentPresenceFeature.Activity(claude.status), pids: [claude.pid], source: source)
      bySurface[claude.surfaceID, default: []].insert(.claude)
      changed.insert(claude.surfaceID)
    }
    return changed
  }
}

extension AgentPresenceFeature.Activity {
  init(_ status: ClaudeSessionFile.Status) {
    switch status {
    case .idle: self = .idle
    case .busy: self = .busy
    case .waiting: self = .awaitingInput
    }
  }
}
