import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// A made-up Kage's end of its socket. Kage's own server hands everything to the main actor; this one answers on a
/// thread of its own, because tests beside it can hold the main actor for longer than a gate waits.
nonisolated final class TestKageServer: Sendable {
  private let path: String
  private let listener: Int32
  private let isStopped = LockIsolated(false)

  init(path: String) throws {
    self.path = path
    listener = socket(AF_UNIX, SOCK_STREAM, 0)
    AgentHookSocketServer.setCloseOnExec(listener)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyMemory(from: $0) } }
    let bound = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    try #require(bound == 0 && listen(listener, 16) == 0)
  }

  /// Hands over one message after the other. Whoever takes it closes its connection.
  func start(_ take: @escaping @Sendable (AgentHookSocketServer.Message) -> Void) {
    let (listener, isStopped) = (listener, isStopped)
    Thread.detachNewThread {
      defer { close(listener) }
      while !isStopped.value {
        var look = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&look, 1, 200) > 0 else { continue }
        let client = accept(listener, nil, nil)
        guard client >= 0 else { continue }
        guard let message = Self.message(from: client) else {
          close(client)
          continue
        }
        take(message)
      }
    }
  }

  func stop() {
    isStopped.setValue(true)
    unlink(path)
  }

  private static func message(from client: Int32) -> AgentHookSocketServer.Message? {
    AgentHookSocketServer.setCloseOnExec(client)
    var noSignal: Int32 = 1
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    var silence = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &silence, socklen_t(MemoryLayout<timeval>.size))
    guard let data = AgentHookSocketServer.readPayload(from: client) else { return nil }
    return switch AgentHookSocketServer.parse(data: data) {
    case .command(let url, _): .command(deeplinkURL: url, clientFD: client)
    case .query(let resource, let params, _): .query(resource: resource, params: params, clientFD: client)
    case nil: nil
    }
  }
}
