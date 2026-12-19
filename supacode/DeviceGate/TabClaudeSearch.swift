import Darwin
import Foundation

nonisolated struct RunningProcess: Equatable, Sendable {
  var identity: ProcessIdentity
  var parent: pid_t
  var user: uid_t
  var terminal: dev_t?
  var group: pid_t
  var foregroundGroup: pid_t

  var isInForeground: Bool { group == foregroundGroup }
}

/// Finds the Claude Code that was started in a tab's session, for a tab whose Claude reports no process number.
nonisolated struct TabClaudeSearch {
  var processes: [RunningProcess]
  var launch: (pid_t) -> ProcessLaunch?
  var servesSession: (pid_t) -> Bool
  var user = getuid()

  func claude(in session: String) -> ProcessIdentity? {
    let known = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { first, _ in first })
    let outermost = processes.filter { process in
      process.user == user && launch(process.identity.pid)?.isClaudeCode(of: session) == true
        && isStartedBySession(process, among: known)
    }
    guard outermost.count > 1 else { return outermost.first?.identity }
    let shown = outermost.filter(\.isInForeground)
    return shown.count == 1 ? shown[0].identity : nil
  }

  /// A session's daemon has no terminal and starts the one program its terminal belongs to, so the way up from a
  /// process of the tab stays in one terminal until it ends at that daemon.
  private func isStartedBySession(_ process: RunningProcess, among known: [pid_t: RunningProcess]) -> Bool {
    guard let terminal = process.terminal else { return false }
    var passed: Set<pid_t> = [process.identity.pid]
    var current = process
    while let parent = known[current.parent], passed.insert(parent.identity.pid).inserted {
      guard parent.terminal == terminal else { return servesSession(parent.identity.pid) }
      if launch(parent.identity.pid)?.isClaudeCode == true { return false }
      current = parent
    }
    return false
  }
}

nonisolated extension ClaudeProcess {
  /// Only Kage's Claude hooks report a process number, so without one, or with an outdated one, the Mac looks itself.
  static func running(in session: String, reported: pid_t?, socket: String, home: URL) -> ClaudeProcess? {
    if let claude = reported.flatMap({ ClaudeProcess($0, session: session, home: home) }) { return claude }
    let search = TabClaudeSearch(
      processes: RunningProcess.all(), launch: ProcessLaunch.of,
      servesSession: { UnixSocket.isBound(by: $0, to: socket) })
    guard let identity = search.claude(in: session),
      let claude = ClaudeProcess(identity.pid, session: session, home: home), claude.identity == identity
    else { return nil }
    return claude
  }
}

nonisolated extension RunningProcess {
  static func all() -> [RunningProcess] {
    var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
    let stride = MemoryLayout<kinfo_proc>.stride
    for _ in 0..<5 {
      var size = 0
      guard sysctl(&query, u_int(query.count), nil, &size, nil, 0) == 0 else { return [] }
      var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 64)
      size = list.count * stride
      if sysctl(&query, u_int(query.count), &list, &size, nil, 0) == 0 {
        return list.prefix(size / stride).filter { Int32($0.kp_proc.p_stat) != SZOMB }.map(RunningProcess.init)
      }
      guard errno == ENOMEM else { return [] }
    }
    return []
  }

  private init(_ info: kinfo_proc) {
    self.init(
      identity: ProcessIdentity(pid: info.kp_proc.p_pid, startedAt: ProcessIdentity.startTime(info)),
      parent: info.kp_eproc.e_ppid, user: info.kp_eproc.e_ucred.cr_uid,
      terminal: info.kp_eproc.e_tdev == -1 ? nil : info.kp_eproc.e_tdev, group: info.kp_eproc.e_pgid,
      foregroundGroup: info.kp_eproc.e_tpgid)
  }
}

nonisolated enum UnixSocket {
  /// Whether this process made the socket at this path. Nothing connects to it.
  static func isBound(by pid: pid_t, to path: String) -> Bool {
    guard let wanted = place(of: path) else { return false }
    return descriptors(of: pid).contains { descriptor in
      boundPath(pid, descriptor).flatMap(place) == wanted
    }
  }

  private struct Place: Equatable {
    var device: dev_t
    var file: ino_t
  }

  private static func place(of path: String) -> Place? {
    var info = stat()
    return lstat(path, &info) == 0 ? Place(device: info.st_dev, file: info.st_ino) : nil
  }

  private static func descriptors(of pid: pid_t) -> [Int32] {
    let stride = MemoryLayout<proc_fdinfo>.stride
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return [] }
    var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride)
    let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
    return list.prefix(max(0, Int(filled)) / stride).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }
      .map(\.proc_fd)
  }

  private static func boundPath(_ pid: pid_t, _ descriptor: Int32) -> String? {
    var info = socket_fdinfo()
    let size = Int32(MemoryLayout<socket_fdinfo>.size)
    guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size,
      info.psi.soi_kind == Int32(SOCKINFO_UN)
    else { return nil }
    return withUnsafeBytes(of: info.psi.soi_proto.pri_un.unsi_addr.ua_sun.sun_path) { raw in
      String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8)
    }
  }
}
