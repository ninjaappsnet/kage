import Darwin
import Foundation

nonisolated struct ProcessIdentity: Codable, Hashable, Sendable {
  var pid: pid_t
  var startedAt: Int64

  static func of(_ pid: pid_t) -> ProcessIdentity? {
    info(pid).map { ProcessIdentity(pid: pid, startedAt: startTime($0)) }
  }

  static func isOwn(_ pid: pid_t) -> Bool { info(pid)?.kp_eproc.e_ucred.cr_uid == getuid() }

  static func sshServer(of pid: pid_t) -> ProcessIdentity? {
    guard let child = info(pid) else { return nil }
    let parentID = child.kp_eproc.e_ppid
    guard parentID > 1, let parent = info(parentID), name(parent).hasPrefix("sshd"),
      parent.kp_eproc.e_ucred.cr_uid == getuid()
    else { return nil }
    return ProcessIdentity(pid: parentID, startedAt: startTime(parent))
  }

  static func end(_ identities: Set<ProcessIdentity>) {
    identities.filter(\.isRunning).forEach { kill($0.pid, SIGTERM) }
    for _ in 0..<10 where identities.contains(where: \.isRunning) {
      usleep(100_000)
    }
    identities.filter(\.isRunning).forEach { kill($0.pid, SIGKILL) }
  }

  var isRunning: Bool { Self.of(pid) == self }

  private static func info(_ pid: pid_t) -> kinfo_proc? {
    var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&query, u_int(query.count), &info, &size, nil, 0) == 0, size > 0,
      Int32(info.kp_proc.p_stat) != SZOMB
    else { return nil }
    return info
  }

  private static func startTime(_ info: kinfo_proc) -> Int64 {
    let time = info.kp_proc.p_un.__p_starttime
    return Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
  }

  private static func name(_ info: kinfo_proc) -> String {
    withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
      String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8) ?? ""
    }
  }
}
