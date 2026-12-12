import Darwin
import Foundation

nonisolated enum DeviceWatchFrame: UInt8, Sendable {
  case size = 1
  case output = 2
  case ended = 3

  func encoded(_ payload: Data) -> Data {
    let length = UInt32(payload.count)
    return Data([rawValue]) + withUnsafeBytes(of: length.bigEndian) { Data($0) } + payload
  }
}

nonisolated struct ZmxMessage: Equatable, Sendable {
  nonisolated enum Tag {
    static let output: UInt8 = 1
    static let info: UInt8 = 6
    static let history: UInt8 = 8
    static let capture: UInt8 = 22
  }

  static let headerSize = 8

  var tag: UInt8
  var payload: Data

  func encoded() -> Data {
    let length = UInt32(payload.count)
    return Data([tag]) + withUnsafeBytes(of: length.littleEndian) { Data($0) } + Data(count: 3) + payload
  }

  static func next(_ buffer: inout Data) -> ZmxMessage? {
    guard buffer.count >= headerSize else { return nil }
    let header = [UInt8](buffer.prefix(headerSize))
    let length = header[1...4].reversed().reduce(0) { $0 << 8 | Int($1) }
    guard buffer.count >= headerSize + length else { return nil }
    let payload = Data(buffer.dropFirst(headerSize).prefix(length))
    buffer = Data(buffer.dropFirst(headerSize + length))
    return ZmxMessage(tag: header[0], payload: payload)
  }
}

nonisolated struct DeviceSessionWatch {
  static let scrollbackRows: UInt32 = 2000
  static let formatVT: UInt8 = 1

  nonisolated enum Problem: Error { case unreachable }

  private let server: Int32
  private let input: Int32
  private let output: Int32
  private var buffer = Data()
  private var hasScreen = false
  private var shell: pid_t?
  private var size: Data?

  init(socketPath: String, input: Int32, output: Int32) throws {
    guard let server = Self.connect(socketPath) else { throw Problem.unreachable }
    self.server = server
    self.input = input
    self.output = output
  }

  mutating func run() {
    defer { close(server) }
    let rows = Self.scrollbackRows.littleEndian
    let capture = Data([Self.formatVT]) + withUnsafeBytes(of: rows) { Data($0) } + Data(count: 3)
    let requests = [
      ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data()),
      ZmxMessage(tag: ZmxMessage.Tag.capture, payload: capture),
      ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data()),
    ]
    guard requests.allSatisfy({ Self.write($0.encoded(), to: server) }) else { return }
    while step() {}
  }

  private mutating func step() -> Bool {
    var polled = [
      pollfd(fd: input, events: Int16(POLLIN), revents: 0), pollfd(fd: server, events: Int16(POLLIN), revents: 0),
    ]
    let ready = poll(&polled, 2, 1000)
    if ready < 0 { return errno == EINTR }
    if polled[0].revents != 0, Self.read(input)?.isEmpty != false { return false }
    if polled[1].revents != 0 {
      guard let data = Self.read(server), !data.isEmpty else {
        _ = send(.ended, Data())
        return false
      }
      buffer.append(data)
      while let message = ZmxMessage.next(&buffer) {
        guard handle(message) else { return false }
      }
    }
    return reportSize()
  }

  private mutating func handle(_ message: ZmxMessage) -> Bool {
    switch message.tag {
    case ZmxMessage.Tag.info where shell == nil:
      shell = Self.processID(message.payload)
      return reportSize()
    case ZmxMessage.Tag.info where !hasScreen:
      let history = ZmxMessage(tag: ZmxMessage.Tag.history, payload: Data([Self.formatVT]))
      return Self.write(history.encoded(), to: server)
    case ZmxMessage.Tag.capture where !hasScreen, ZmxMessage.Tag.history where !hasScreen:
      hasScreen = true
      return send(.output, message.payload)
    case ZmxMessage.Tag.output where hasScreen:
      return send(.output, message.payload)
    default:
      return true
    }
  }

  private mutating func reportSize() -> Bool {
    guard let shell, let current = Self.terminalSize(of: shell), current != size else { return true }
    size = current
    return send(.size, current)
  }

  private func send(_ frame: DeviceWatchFrame, _ payload: Data) -> Bool {
    Self.write(frame.encoded(payload), to: output)
  }

  private static func processID(_ info: Data) -> pid_t? {
    guard info.count >= 12 else { return nil }
    return [UInt8](info)[8..<12].reversed().reduce(0) { $0 << 8 | pid_t($1) }
  }

  private static func terminalSize(of pid: pid_t) -> Data? {
    var info = proc_bsdinfo()
    let length = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, length) == length,
      let name = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR)
    else { return nil }
    let descriptor = open("/dev/" + String(cString: name), O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var size = winsize()
    guard ioctl(descriptor, TIOCGWINSZ, &size) == 0, size.ws_row > 0, size.ws_col > 0 else { return nil }
    return [size.ws_row, size.ws_col].reduce(Data()) { data, value in
      data + withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
  }

  private static func read(_ descriptor: Int32) -> Data? {
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
    return count < 0 ? nil : Data(chunk.prefix(count))
  }

  private static func write(_ data: Data, to descriptor: Int32) -> Bool {
    var rest = data[...]
    while !rest.isEmpty {
      let count = rest.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { return false }
      rest = rest.dropFirst(count)
    }
    return true
  }

  private static func connect(_ path: String) -> Int32? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { target in
      bytes.withUnsafeBytes { target.copyMemory(from: $0) }
    }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, length) }
    }
    guard result == 0 else {
      close(descriptor)
      return nil
    }
    return descriptor
  }
}
