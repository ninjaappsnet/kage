import Darwin
import Foundation

nonisolated extension RunningClaude {
  static func all(
    sockets: String = ZmxSocketBudget.socketDir(), home: URL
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
