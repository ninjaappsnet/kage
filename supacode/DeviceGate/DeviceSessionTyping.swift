import Darwin
import Foundation

nonisolated struct DeviceSessionTyping {
  static let patience = Duration.seconds(2)

  private var keyboard: SessionKeyboard
  private let input: Int32
  private let output: Int32
  private var takenBy: ContinuousClock.Instant?

  init(socketPath: String, input: Int32, output: Int32) throws {
    keyboard = try SessionKeyboard(socketPath: socketPath)
    self.input = input
    self.output = output
  }

  mutating func run() {
    defer { keyboard.close() }
    guard DeviceSessionWatch.write(Data([DeviceTypingSignal.opened.rawValue]), to: output) else { return }
    while step() {}
  }

  private mutating func step() -> Bool {
    let hasHungUp = takenBy != nil
    var polled = [
      pollfd(fd: keyboard.server, events: Int16(POLLIN), revents: 0),
      pollfd(fd: hasHungUp ? -1 : input, events: Int16(POLLIN), revents: 0),
    ]
    let ready = poll(&polled, 2, DeviceSessionWatch.pollTimeout(until: takenBy, from: .now))
    if ready < 0 { return errno == EINTR }
    if let takenBy, takenBy <= .now { return false }
    if polled[0].revents != 0, !isStillWaitedFor(keyboard.read()) { return false }
    if polled[1].revents != 0 { return passOn(DeviceSessionWatch.read(input) ?? Data()) }
    return true
  }

  private mutating func passOn(_ typed: Data) -> Bool {
    guard typed.isEmpty else { return keyboard.type(typed) }
    takenBy = .now.advanced(by: Self.patience)
    return keyboard.askForAnAnswer()
  }

  private func isStillWaitedFor(_ printed: [ZmxMessage]?) -> Bool {
    printed.map { $0.allSatisfy { $0.tag != ZmxMessage.Tag.info } } ?? false
  }
}
