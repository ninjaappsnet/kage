import ConcurrencyExtras
import Darwin
import Foundation
import Testing

/// How a test's SSH server gets its connections.
nonisolated enum SSHDStart: String, CaseIterable, Sendable {
  /// One sshd that listens (-D).
  case listens
  /// An sshd for each connection, handed the accepted socket (-i), as launchd starts this Mac's own.
  case isHandedTheConnection
}

/// Listens the way launchd does for this Mac's sshd and starts an sshd with every connection as its input and output.
nonisolated final class ConnectionHandingSSHD: Sendable {
  private let listeners: [Int32]
  private let servers = LockIsolated<[Process]>([])

  init(config: URL, port: UInt16) throws {
    listeners = try ["127.0.0.1", "::1"].map { try Self.listener($0, port) }
    let arguments = ["-i", "-f", config.path(percentEncoded: false)]
    for listener in listeners {
      Thread.detachNewThread { [servers] in
        while true {
          let connection = accept(listener, nil, nil)
          guard connection >= 0 else { return }
          try? Self.serve(connection, arguments, servers)
        }
      }
    }
  }

  func stop() {
    listeners.forEach { close($0) }
    servers.withValue { for server in $0 where server.isRunning { server.terminate() } }
  }

  private static func serve(_ connection: Int32, _ arguments: [String], _ servers: LockIsolated<[Process]>) throws {
    let connection = FileHandle(fileDescriptor: connection, closeOnDealloc: true)
    let server = Process()
    server.executableURL = URL(filePath: "/usr/sbin/sshd")
    server.arguments = arguments
    server.standardInput = connection
    server.standardOutput = connection
    server.standardError = FileHandle.nullDevice
    try server.run()
    servers.withValue { $0.append(server) }
    try connection.close()
  }

  private static func listener(_ address: String, _ port: UInt16) throws -> Int32 {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    hints.ai_flags = AI_NUMERICHOST
    var found: UnsafeMutablePointer<addrinfo>?
    try #require(getaddrinfo(address, String(port), &hints, &found) == 0)
    defer { freeaddrinfo(found) }
    let place = try #require(found?.pointee)
    let listener = socket(place.ai_family, SOCK_STREAM, 0)
    var reuses: Int32 = 1
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuses, socklen_t(MemoryLayout<Int32>.size))
    try #require(bind(listener, place.ai_addr, place.ai_addrlen) == 0 && listen(listener, 16) == 0)
    return listener
  }
}
