import Darwin
import Foundation

nonisolated struct DeviceSessionTyping {
  static let patience = Duration.seconds(2)

  private let server: Int32
  private let input: Int32
  private let output: Int32
  private var buffer = Data()
  private var takenBy: ContinuousClock.Instant?

  init(socketPath: String, input: Int32, output: Int32) throws {
    guard let server = DeviceSessionWatch.connect(socketPath) else { throw DeviceGateRefusal.unknownTarget }
    self.server = server
    self.input = input
    self.output = output
  }

  mutating func run() {
    defer { close(server) }
    guard DeviceSessionWatch.write(Data([DeviceTypingSignal.opened.rawValue]), to: output) else { return }
    while step() {}
  }

  private mutating func step() -> Bool {
    let hasHungUp = takenBy != nil
    var polled = [
      pollfd(fd: server, events: Int16(POLLIN), revents: 0),
      pollfd(fd: hasHungUp ? -1 : input, events: Int16(POLLIN), revents: 0),
    ]
    let ready = poll(&polled, 2, DeviceSessionWatch.pollTimeout(until: takenBy, from: .now))
    if ready < 0 { return errno == EINTR }
    if let takenBy, takenBy <= .now { return false }
    if polled[0].revents != 0, !dropWhatTheSessionPrints() { return false }
    if polled[1].revents != 0 { return passOn(DeviceSessionWatch.read(input) ?? Data()) }
    return true
  }

  private mutating func passOn(_ typed: Data) -> Bool {
    if typed.isEmpty { return askWhetherAllIsTaken() }
    return DeviceSessionWatch.write(ZmxMessage(tag: ZmxMessage.Tag.send, payload: typed).encoded(), to: server)
  }

  /// zmx drops what it has not read yet when a connection closes, and answers in the order it was asked.
  private mutating func askWhetherAllIsTaken() -> Bool {
    takenBy = .now.advanced(by: Self.patience)
    return DeviceSessionWatch.write(ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data()).encoded(), to: server)
  }

  private mutating func dropWhatTheSessionPrints() -> Bool {
    guard let data = DeviceSessionWatch.read(server), !data.isEmpty else { return false }
    buffer.append(data)
    while let message = ZmxMessage.next(&buffer) {
      if message.tag == ZmxMessage.Tag.info { return false }
    }
    return true
  }
}
