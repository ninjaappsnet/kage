import Darwin
import Foundation

/// Looks for the Claude that a new tab starts, until it can take its first message.
nonisolated struct DeviceClaudeSearch {
  nonisolated enum Turn: Sendable {
    case starting(DeviceClaudeStart)
    case ready(ClaudeProcess)
  }

  nonisolated struct Shell: Equatable, Sendable {
    var unread: Int
    var isInForeground: Bool
  }

  /// A shell also has the foreground for a moment before the program it starts does.
  static let bareFor: Duration = .seconds(2)
  static let asksKageEvery: Duration = .seconds(1)

  var find: () -> ClaudeProcess?
  /// What Kage heard Claude ask.
  var waiting: () -> ClaudeWaiting?
  var shell: () -> Shell?
  private var claude: ClaudeProcess?
  private var bareSince: ContinuousClock.Instant?
  private var asked: (at: ContinuousClock.Instant, answer: ClaudeWaiting?)?

  init(
    find: @escaping () -> ClaudeProcess?, waiting: @escaping () -> ClaudeWaiting?, shell: @escaping () -> Shell?
  ) {
    self.find = find
    self.waiting = waiting
    self.shell = shell
  }

  mutating func next(at now: ContinuousClock.Instant) -> Turn {
    if claude?.identity.isRunning != true { claude = find() }
    guard let claude else { return .starting(DeviceClaudeStart(because: withoutClaude(at: now))) }
    bareSince = nil
    let file = claude.file
    if let file, file.status == .idle || claude.hasConversation(file.sessionID) { return .ready(claude) }
    if let waiting = kagesWord(at: now) { return .starting(DeviceClaudeStart(because: .asks, words: waiting.words)) }
    if file?.status == .waiting { return .starting(DeviceClaudeStart(because: .asks)) }
    return .starting(DeviceClaudeStart(because: file == nil ? .noStateFile : nil))
  }

  private mutating func withoutClaude(at now: ContinuousClock.Instant) -> DeviceClaudeStart.Reason? {
    let shell = shell()
    guard let shell, shell.unread == 0, shell.isInForeground else {
      bareSince = nil
      return shell.map { $0.unread > 0 } == true ? .shellBusy : nil
    }
    let since = bareSince ?? now
    bareSince = since
    return now - since >= Self.bareFor ? .notRunning : nil
  }

  private mutating func kagesWord(at now: ContinuousClock.Instant) -> ClaudeWaiting? {
    if let asked, now - asked.at < Self.asksKageEvery { return asked.answer }
    let answer = waiting()
    asked = (now, answer)
    return answer
  }
}

nonisolated extension ClaudeProcess {
  fileprivate func hasConversation(_ sessionID: String) -> Bool {
    if case .none = ClaudeConversationFolder(projects: folder + "/projects").conversation(sessionID) { return false }
    return true
  }
}

/// The shell of a session, asked for once while it runs.
nonisolated struct SessionShell {
  static let patience: Duration = .seconds(1)

  let socketPath: String
  private var process: ProcessIdentity?

  init(socketPath: String) { self.socketPath = socketPath }

  mutating func look() -> DeviceClaudeSearch.Shell? {
    if process?.isRunning != true { process = ask().flatMap(ProcessIdentity.of) }
    guard let pid = process?.pid, let running = RunningProcess.of(pid), let unread = TerminalInput.unread(of: pid)
    else { return nil }
    return DeviceClaudeSearch.Shell(unread: unread, isInForeground: running.isInForeground)
  }

  private func ask() -> pid_t? {
    guard var keyboard = try? SessionKeyboard(socketPath: socketPath) else { return nil }
    defer { keyboard.close() }
    guard keyboard.askForAnAnswer() else { return nil }
    let deadline = ContinuousClock.now + Self.patience
    while .now < deadline {
      var polled = pollfd(fd: keyboard.server, events: Int16(POLLIN), revents: 0)
      guard poll(&polled, 1, DeviceSessionWatch.pollTimeout(until: deadline, from: .now)) > 0,
        let messages = keyboard.read()
      else { return nil }
      if let shell = messages.first(where: { $0.tag == ZmxMessage.Tag.info })?.shellProcess { return shell }
    }
    return nil
  }
}
