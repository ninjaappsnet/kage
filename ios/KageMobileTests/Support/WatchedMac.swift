import Darwin
import Foundation
import Synchronization
import Testing

/// The Mac's sshd behind a relay that knows its own connections there. All tests share one sshd and its log, and what
/// another test left behind ends late; this reads only what sshd says about the connections made through `port`.
final class WatchedMac: Sendable {
  let port: Int
  private let mac: KageE2E
  private let logBefore: Int
  private let connections: Connections
  private let arrivals: any DispatchSourceRead

  init(_ mac: KageE2E) throws {
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    var address = StallingRelay.address(0)
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let isBound = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &length) == 0
      }
    }
    try #require(isBound)
    let connections = Connections()
    let target = UInt16(mac.port)
    (self.mac, self.connections, logBefore) = (mac, connections, mac.sshdLog.count)
    port = Int(UInt16(bigEndian: address.sin_port))
    arrivals = DispatchSource.makeReadSource(
      fileDescriptor: listener, queue: DispatchQueue(label: "net.ninjaapps.kage.tests.watched-mac"))
    arrivals.setEventHandler { connections.relay(accept(listener, nil, nil), to: target) }
    arrivals.setCancelHandler { close(listener) }
    arrivals.activate()
  }

  deinit { arrivals.cancel() }

  /// What sshd wrote about the connections made through this relay.
  var log: String { connections.lines(of: mac.sshdLog.dropFirst(logBefore)) }

  func connectionsEnded(_ count: Int, within seconds: Double = 5) async -> Bool {
    await logs(within: seconds) { KageE2E.connectionsEnded(in: $0[...]) == count }
  }

  func logs(within seconds: Double, _ matches: @escaping @Sendable (String) -> Bool) async -> Bool {
    await mac.waitForSSHDLog(within: seconds) { [connections, logBefore] log in
      matches(connections.lines(of: log.dropFirst(logBefore)))
    }
  }

  private final class Connections: Sendable {
    private let ports = Mutex<Set<Substring>>([])

    func lines(of log: Substring) -> String {
      let ports = ports.withLock { $0 }
      return log.split(whereSeparator: \.isNewline)
        .filter { line in line.firstMatch(of: /port (\d+)/).map { ports.contains($0.output.1) } ?? false }
        .joined(separator: "\n")
    }

    func relay(_ app: Int32, to target: UInt16) {
      let mac = socket(AF_INET, SOCK_STREAM, 0)
      for end in [app, mac] {
        var isOn: Int32 = 1
        setsockopt(end, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
      }
      var address = StallingRelay.address(target)
      var length = socklen_t(MemoryLayout<sockaddr_in>.size)
      let isConnected = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          connect(mac, $0, length) == 0 && getsockname(mac, $0, &length) == 0
        }
      }
      guard isConnected else {
        close(app)
        close(mac)
        return
      }
      _ = ports.withLock { $0.insert(Substring(String(UInt16(bigEndian: address.sin_port)))) }
      let down = DispatchSemaphore(value: 0)
      Thread.detachNewThread {
        StallingRelay.copy(from: mac, to: app) { _ in }
        down.signal()
      }
      Thread.detachNewThread {
        StallingRelay.copy(from: app, to: mac) { _ in }
        down.wait()
        close(app)
        close(mac)
      }
    }
  }
}
