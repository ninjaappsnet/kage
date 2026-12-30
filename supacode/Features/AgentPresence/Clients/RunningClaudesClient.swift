import ComposableArchitecture
import Foundation

/// The Claude Code in a tab, found by its process. Claude Code asks the terminal once, at its start, whether it takes
/// status reports. Without an answer it never sends one, and nothing else says that it is there.
nonisolated struct RunningClaude: Equatable, Sendable {
  var surfaceID: UUID
  var pid: pid_t
  var status: ClaudeSessionFile.Status
}

nonisolated struct RunningClaudesClient: Sendable {
  static let interval: Duration = .seconds(5)

  var find: @Sendable () async -> [RunningClaude]
}

nonisolated extension RunningClaudesClient: DependencyKey {
  static let liveValue = RunningClaudesClient { await look() }
  static let testValue = RunningClaudesClient { [] }

  @concurrent private static func look() async -> [RunningClaude] {
    RunningClaude.all(home: FileManager.default.homeDirectoryForCurrentUser)
  }
}

nonisolated extension DependencyValues {
  var runningClaudes: RunningClaudesClient {
    get { self[RunningClaudesClient.self] }
    set { self[RunningClaudesClient.self] = newValue }
  }
}
