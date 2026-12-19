import Darwin
import Foundation

nonisolated struct ClaudeLook: Sendable {
  var claude: ClaudeProcess
  var sessionID: String
  var shell: pid_t

  func obstacle() -> DeviceSayObstacle? {
    guard let running = RunningProcess.of(claude.identity.pid), running.identity == claude.identity,
      running.isInForeground, let terminal = running.terminal, terminal == RunningProcess.of(shell)?.terminal
    else { return .notRunning }
    guard let file = claude.file else { return .notReady }
    if file.status == .waiting { return .waiting }
    guard file.sessionID == sessionID else { return .otherConversation }
    return file.status == nil ? .notReady : nil
  }
}

nonisolated enum TerminalInput {
  /// FIONREAD, a macro Swift doesn't import.
  private static let countUnread = UInt(0x4004_667F)

  /// Held open, the terminal would keep the session alive after its shell ends.
  static func unread(of process: pid_t) -> Int? {
    guard let terminal = RunningProcess.of(process)?.terminal, let name = devname(terminal, S_IFCHR) else { return nil }
    let descriptor = open("/dev/" + String(cString: name), O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var count: Int32 = 0
    return ioctl(descriptor, countUnread, &count) == 0 ? Int(count) : nil
  }
}
