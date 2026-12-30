import ComposableArchitecture
import Darwin
import Foundation

/// The Claude Code in a tab, found by its process. Claude Code asks the terminal once, at its start, whether it takes
/// status reports. Without an answer it never sends one, and nothing else says that it is there.
nonisolated struct RunningClaude: Equatable, Sendable {
  var surfaceID: UUID
  var pid: pid_t
  var status: ClaudeSessionFile.Status

  static func all(
    sockets: String = ZmxSocketBudget.socketDir(), home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> [RunningClaude] {
    let processes = RunningProcess.all()
    let user = getuid()
    var launches: [pid_t: ProcessLaunch] = [:]
    for process in processes where process.user == user && process.terminal != nil {
      launches[process.identity.pid] = ProcessLaunch.of(process.identity.pid)
    }
    let surfaces = Set(
      launches.values.filter(\.isClaudeCode)
        .compactMap { $0.environment["SUPACODE_SURFACE_ID"].flatMap(UUID.init(uuidString:)) })
    return surfaces.compactMap { surface in
      let session = ZmxSessionID.make(surfaceID: surface)
      let search = TabClaudeSearch(
        processes: processes, launch: { launches[$0] },
        servesSession: { UnixSocket.isBound(by: $0, to: sockets + "/" + session) })
      guard let identity = search.claude(in: session),
        let claude = ClaudeProcess(identity.pid, session: session, home: home), claude.identity == identity,
        let status = claude.file?.status
      else { return nil }
      return RunningClaude(surfaceID: surface, pid: identity.pid, status: status)
    }
  }
}

nonisolated struct RunningClaudesClient: Sendable {
  static let interval: Duration = .seconds(5)

  var find: @Sendable () async -> [RunningClaude]
}

nonisolated extension RunningClaudesClient: DependencyKey {
  static let liveValue = RunningClaudesClient { await look() }
  static let testValue = RunningClaudesClient { [] }

  @concurrent private static func look() async -> [RunningClaude] { RunningClaude.all() }
}

nonisolated extension DependencyValues {
  var runningClaudes: RunningClaudesClient {
    get { self[RunningClaudesClient.self] }
    set { self[RunningClaudesClient.self] = newValue }
  }
}
