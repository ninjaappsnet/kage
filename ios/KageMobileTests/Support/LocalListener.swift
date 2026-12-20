import Foundation
import Testing

/// Listens on this device and says whether anything connected.
final class LocalListener {
  private let listening: Int32
  let address: String

  init() throws {
    let listening = socket(AF_INET, SOCK_STREAM, 0)
    self.listening = listening
    let wanted = StallingRelay.address(0)
    let isBound = withUnsafePointer(to: wanted) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listening, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
      }
    }
    try #require(isBound && listen(listening, 8) == 0 && fcntl(listening, F_SETFL, O_NONBLOCK) == 0)
    var bound = sockaddr_in()
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &bound) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listening, $0, &size) }
    }
    address = "http://127.0.0.1:\(UInt16(bigEndian: bound.sin_port))"
  }

  deinit { close(listening) }

  var wasAsked: Bool {
    let connection = accept(listening, nil, nil)
    guard connection >= 0 else { return false }
    close(connection)
    return true
  }
}
