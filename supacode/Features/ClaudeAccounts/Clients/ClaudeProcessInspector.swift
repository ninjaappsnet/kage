import Darwin
import Foundation

/// Reads a running Claude Code process for `ClaudeLaunchReplay`: its argv and
/// start environment (`KERN_PROCARGS2`, readable for this user's processes
/// without privileges), its parent, and the conversation in its config
/// directory's `sessions/<pid>.json`. Everything returns nil when the process is
/// gone or unreadable, so a restart falls back to the plain resume command.
nonisolated enum ClaudeProcessInspector {
  /// The relaunch command for the Claude Code session among `pids` (the pids the
  /// presence hooks reported for one surface), or nil.
  static func relaunch(pids: Set<pid_t>) -> ClaudeLaunchReplay.Relaunch? {
    guard let pid = ClaudeLaunchReplay.rootPID(of: pids, parent: parentPID(of:)),
      let launch = launch(pid: pid),
      ClaudeLaunchReplay.programArguments(launch.arguments) != nil
    else { return nil }
    let parentEnvironment = parentPID(of: pid).flatMap { self.launch(pid: $0)?.environment }
    return ClaudeLaunchReplay.relaunch(
      launch: launch,
      parentEnvironment: parentEnvironment,
      sessionID: sessionID(pid: pid, environment: launch.environment)
    )
  }

  /// argv and the environment `pid` was started with.
  static func launch(pid: pid_t) -> ClaudeLaunchReplay.Launch? { ProcessLaunch.of(pid) }

  static func parentPID(of pid: pid_t) -> pid_t? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    let parent = pid_t(info.pbi_ppid)
    return parent > 1 ? parent : nil
  }

  /// The conversation `pid` is in, from the config directory it runs under
  /// (`CLAUDE_CONFIG_DIR`, else `~/.claude`): sessions are kept per account.
  static func sessionID(pid: pid_t, environment: [String: String]) -> String? {
    let directory =
      environment[ClaudeAccount.configDirectoryVariable].map { URL(filePath: $0, directoryHint: .isDirectory) }
      ?? ClaudeAccount.hubDirectory()
    let file = directory.appending(path: "sessions/\(pid).json", directoryHint: .notDirectory)
    guard let data = try? Data(contentsOf: file) else { return nil }
    return ClaudeLaunchReplay.sessionID(fromSessionFile: data, pid: pid)
  }
}
