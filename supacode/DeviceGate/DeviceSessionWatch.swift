import Darwin
import Foundation

nonisolated struct DeviceSessionWatch {
  var now: () -> ContinuousClock.Instant = { .now }
  var terminalSize = DeviceTerminalSize.reader()
  var silence = DeviceConnectionSilence.never

  private let server: Int32
  private let input: Int32
  private let output: Int32
  private var buffer = Data()
  private var follower = DeviceScreenFollower()

  init(socketPath: String, input: Int32, output: Int32) throws {
    guard let server = Self.connect(socketPath) else { throw DeviceGateRefusal.unknownTarget }
    self.server = server
    self.input = input
    self.output = output
  }

  mutating func run() {
    defer { close(server) }
    guard perform(follower.start()) else { return }
    while step() {}
  }

  private mutating func step() -> Bool {
    var polled = [
      pollfd(fd: input, events: Int16(POLLIN), revents: 0), pollfd(fd: server, events: Int16(POLLIN), revents: 0),
    ]
    let wait = Self.pollTimeout(until: follower.deadline, from: now())
    guard let ready = silence.poll(&polled, device: 0, upTo: wait) else { return false }
    if ready < 0 { return errno == EINTR }
    if polled[0].revents != 0, Self.read(input)?.isEmpty != false { return false }
    if polled[1].revents != 0 {
      guard let data = Self.read(server), !data.isEmpty else {
        _ = perform(follower.end())
        return false
      }
      buffer.append(data)
      while let message = ZmxMessage.next(&buffer) {
        guard perform(follower.receive(message, at: now(), sizeOf: terminalSize)) else { return false }
      }
    }
    return perform(follower.tick(at: now(), sizeOf: terminalSize))
  }

  static func pollTimeout(until deadline: ContinuousClock.Instant?, from now: ContinuousClock.Instant) -> Int32 {
    guard let deadline else { return -1 }
    return Int32(max(0, (now.duration(to: deadline) / .milliseconds(1)).rounded(.up)))
  }

  private func perform(_ steps: [DeviceScreenFollower.Step]) -> Bool {
    steps.allSatisfy { step in
      switch step {
      case .ask(let message):
        _ = Self.write(message.encoded(), to: server)
        return true
      case .show(let frame, let payload): return Self.write(frame.encoded(payload), to: output)
      }
    }
  }

  static func read(_ descriptor: Int32) -> Data? {
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
    return count < 0 ? nil : Data(chunk.prefix(count))
  }

  static func write(_ data: Data, to descriptor: Int32) -> Bool {
    var rest = data[...]
    while !rest.isEmpty {
      let count = rest.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { return false }
      rest = rest.dropFirst(count)
    }
    return true
  }

  static func connect(_ path: String) -> Int32? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { target in
      bytes.withUnsafeBytes { target.copyMemory(from: $0) }
    }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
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

nonisolated extension DeviceSessionWatch {
  /// Whether a daemon serves this session. A socket can outlive its daemon.
  static func isServed(_ socketPath: String) -> Bool {
    guard let server = connect(socketPath) else { return false }
    close(server)
    return true
  }
}

nonisolated extension DeviceTerminalSize {
  static func reader() -> DeviceScreenFollower.SizeReader {
    var known: (device: UInt32, path: String)?
    return { process in
      var info = proc_bsdinfo()
      let length = Int32(MemoryLayout<proc_bsdinfo>.stride)
      guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, length) == length else { return nil }
      if known?.device != info.e_tdev {
        known = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR).map { (info.e_tdev, "/dev/" + String(cString: $0)) }
      }
      return known.flatMap { DeviceTerminalSize(terminal: $0.path) }
    }
  }

  private init?(terminal path: String) {
    let descriptor = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var size = winsize()
    guard ioctl(descriptor, TIOCGWINSZ, &size) == 0, size.ws_row > 0, size.ws_col > 0 else { return nil }
    self.init(rows: Int(size.ws_row), columns: Int(size.ws_col))
  }
}
