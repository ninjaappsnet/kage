import Darwin

/// A zmx daemon that was killed leaves its socket file behind, and attaching
/// to that starts a new shell. Only a connection tells whether one answers;
/// nothing is ever written to it.
nonisolated enum ZmxSessionSocket {
  static func answers(at path: String) -> Bool {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

    let connection = socket(AF_UNIX, SOCK_STREAM, 0)
    guard connection >= 0 else { return false }
    defer { close(connection) }
    guard fcntl(connection, F_SETFD, FD_CLOEXEC) == 0, fcntl(connection, F_SETFL, O_NONBLOCK) == 0 else { return false }
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(connection, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    } == 0
  }
}
