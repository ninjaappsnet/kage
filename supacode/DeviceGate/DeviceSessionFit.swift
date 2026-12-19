import Darwin
import Foundation

nonisolated struct DeviceSizeFitter {
  nonisolated enum Outcome: Equatable, Sendable {
    case fitted
    case refused(DeviceGateRefusal)
  }

  static let patience = Duration.seconds(2)

  let deadline: ContinuousClock.Instant
  private(set) var outcome: Outcome?
  private let size: DeviceTerminalSize
  private var hasLead = false

  init(_ size: DeviceTerminalSize, at now: ContinuousClock.Instant) {
    self.size = size
    deadline = now.advanced(by: Self.patience)
  }

  func start() -> [ZmxMessage] { [ZmxMessage(tag: ZmxMessage.Tag.input, payload: Data())] }

  mutating func receive(_ message: ZmxMessage, sizeOf: DeviceScreenFollower.SizeReader) -> [ZmxMessage] {
    switch message.tag {
    case ZmxMessage.Tag.resize where !hasLead:
      hasLead = true
      return [.resize(to: size), ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data())]
    case ZmxMessage.Tag.info where hasLead:
      let found = message.shellProcess.flatMap(sizeOf)
      outcome = found == size ? .fitted : .refused(.failed)
      return []
    default: return []
    }
  }

  mutating func tick(at now: ContinuousClock.Instant) {
    guard outcome == nil, now >= deadline else { return }
    outcome = .refused(hasLead ? .failed : .sessionTooOld)
  }
}

nonisolated extension ZmxMessage {
  fileprivate static func resize(to size: DeviceTerminalSize) -> ZmxMessage {
    let sides = [size.rows, size.columns, 0, 0].flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
    return ZmxMessage(tag: Tag.resize, payload: Data(sides))
  }

  fileprivate var shellProcess: pid_t? {
    guard payload.count >= 12 else { return nil }
    return [UInt8](payload)[8..<12].reversed().reduce(0) { $0 << 8 | pid_t($1) }
  }
}

nonisolated struct DeviceSessionFit {
  private let server: Int32
  private var fitter: DeviceSizeFitter
  private var buffer = Data()
  private let sizeOf = DeviceTerminalSize.reader()

  init(socketPath: String, _ size: DeviceTerminalSize) throws {
    guard let server = DeviceSessionWatch.connect(socketPath) else { throw DeviceGateRefusal.unknownTarget }
    self.server = server
    fitter = DeviceSizeFitter(size, at: .now)
  }

  mutating func run() throws(DeviceGateRefusal) {
    defer { close(server) }
    try send(fitter.start())
    while true {
      switch fitter.outcome {
      case .fitted: return
      case .refused(let refusal): throw refusal
      case nil: try step()
      }
    }
  }

  private mutating func step() throws(DeviceGateRefusal) {
    var polled = [pollfd(fd: server, events: Int16(POLLIN), revents: 0)]
    let ready = poll(&polled, 1, DeviceSessionWatch.pollTimeout(until: fitter.deadline, from: .now))
    if ready > 0 {
      guard let data = DeviceSessionWatch.read(server), !data.isEmpty else { throw .unknownTarget }
      buffer.append(data)
      while let message = ZmxMessage.next(&buffer) { try send(fitter.receive(message, sizeOf: sizeOf)) }
    }
    fitter.tick(at: .now)
  }

  private func send(_ messages: [ZmxMessage]) throws(DeviceGateRefusal) {
    for message in messages where !DeviceSessionWatch.write(message.encoded(), to: server) { throw .unknownTarget }
  }
}
