import Darwin
import Foundation

nonisolated final class DeviceSay {
  nonisolated enum End: Equatable, Sendable {
    case left
    case ended
    case malformed
  }

  var silence = DeviceConnectionSilence.never

  private let findClaude: () -> ClaudeProcess?
  private let turn: DeviceSayTurn
  private var keyboard: SessionKeyboard
  private let input: Int32
  private let output: FileHandle
  private let connected = ContinuousClock.now
  private var received = Data()
  private var reports = ClaudeReports()
  private var asked = 0
  private var answered = 0
  private var screensAsked = 0
  private var screensSeen = 0
  private var lastScreen = ""
  private var shell: pid_t?
  private var isServed = true
  private var hasLeft = false
  private var known: Set<UUID> = []

  init(
    socketPath: String, findClaude: @escaping () -> ClaudeProcess?, turn: DeviceSayTurn, input: Int32, output: Int32
  ) throws {
    keyboard = try SessionKeyboard(socketPath: socketPath)
    self.findClaude = findClaude
    self.turn = turn
    self.input = input
    self.output = FileHandle(fileDescriptor: output, closeOnDealloc: false)
  }

  deinit { keyboard.close() }

  func run() throws -> End {
    guard send(.opened) else { return .left }
    while true {
      while let line = nextLine() {
        guard let message = try? DeviceSayWire.message(line) else { return .malformed }
        guard known.insert(message.id).inserted else { continue }
        guard let outcome = try answer(message), send(.answered(id: message.id, outcome: outcome)) else { return .left }
      }
      if received.count > DeviceSayWire.longestLine { return .malformed }
      if hasLeft { return .left }
      guard isServed else { return .ended }
      wait(until: nil, alsoForDevice: true)
    }
  }

  private func answer(_ message: DeviceSayMessage) throws -> DeviceSayOutcome? {
    let text = DeviceSayText(message.text)
    if let obstacle = text.obstacle { return .notTyped(obstacle) }
    guard try turn.begin(by: .now + DeviceSayText.mostTime, whileWaiting: { listen(for: .milliseconds(20)) }) else {
      return .notTyped(.anotherMessage)
    }
    defer { turn.end() }
    let lastMark: Unicode.Scalar?
    switch turn.lastMark {
    case .success(let mark): lastMark = mark
    case .failure(let obstacle): return .notTyped(obstacle)
    }
    let deadline = ContinuousClock.now + DeviceSayText.mostTime
    if let obstacle = catchUp(by: deadline) { return .notTyped(obstacle) }
    guard let shell, let claude = findClaude() else { return .notTyped(.notRunning) }
    let look = ClaudeLook(claude: claude, sessionID: message.sessionID, shell: shell)
    let typing = DeviceSayTyping(
      now: { .now }, catchUp: catchUp, screen: screen, listen: listen,
      quietSince: { [self] in reports.last ?? connected },
      look: look.obstacle, write: { [self] in keyboard.type($0) }, remember: turn.keep,
      isTaken: { TerminalInput.unread(of: shell) == 0 },
      isWanted: { [self] in
        hearDevice()
        return !hasLeft
      })
    let outcome = typing.type(text, after: lastMark, by: deadline)
    if outcome == .typedAndReturned { _ = catchUp(by: .now + DeviceSessionTyping.patience) }
    return outcome
  }

  private func catchUp(by deadline: ContinuousClock.Instant) -> DeviceSayObstacle? {
    asked += 1
    guard keyboard.askForAnAnswer() else { return .notRunning }
    while isServed, answered < asked, .now < deadline { wait(until: deadline) }
    guard isServed else { return .notRunning }
    return answered < asked ? .outOfTime : nil
  }

  private func screen(styled: Bool, by deadline: ContinuousClock.Instant) -> Result<String, DeviceSayObstacle> {
    screensAsked += 1
    guard keyboard.askForTheScreen(styled: styled) else { return .failure(.notRunning) }
    while isServed, screensSeen < screensAsked, .now < deadline { wait(until: deadline) }
    guard isServed else { return .failure(.notRunning) }
    return screensSeen < screensAsked ? .failure(.outOfTime) : .success(lastScreen)
  }

  private func listen(for time: Duration) {
    let end = ContinuousClock.now + time
    while isServed, .now < end { wait(until: end) }
  }

  private func hearDevice() {
    var polled = [pollfd(fd: input, events: Int16(POLLIN), revents: 0)]
    if let ready = silence.poll(&polled, device: 0, upTo: 0), ready > 0 { readDevice() }
  }

  private func wait(until deadline: ContinuousClock.Instant?, alsoForDevice: Bool = false) {
    var polled = [
      pollfd(fd: keyboard.server, events: Int16(POLLIN), revents: 0),
      pollfd(fd: alsoForDevice ? input : -1, events: Int16(POLLIN), revents: 0),
    ]
    let wait = DeviceSessionWatch.pollTimeout(until: deadline, from: .now)
    guard let ready = silence.poll(&polled, device: 1, upTo: wait) else {
      hasLeft = true
      return
    }
    guard ready > 0 else { return }
    if polled[0].revents != 0 { readSession() }
    if polled[1].revents != 0 { readDevice() }
  }

  private func readSession() {
    guard let messages = keyboard.read() else {
      isServed = false
      return
    }
    for message in messages {
      if message.tag == ZmxMessage.Tag.output { reports.read(message.payload, at: .now) }
      if message.tag == ZmxMessage.Tag.capture {
        screensSeen += 1
        lastScreen = String(bytes: message.payload, encoding: .utf8) ?? ""
      }
      guard message.tag == ZmxMessage.Tag.info else { continue }
      answered += 1
      shell = message.shellProcess
    }
  }

  private func readDevice() {
    guard let data = DeviceSessionWatch.read(input), !data.isEmpty else {
      hasLeft = true
      return
    }
    received += data
  }

  private func nextLine() -> Data? {
    guard let end = received.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
    defer { received = Data(received[(end + 1)...]) }
    return Data(received[..<end])
  }

  private func send(_ frame: DeviceSayFrame) -> Bool {
    (try? output.write(contentsOf: DeviceSayWire.line(frame))) != nil
  }
}
