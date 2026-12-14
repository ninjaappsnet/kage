import Darwin
import Foundation
import Synchronization
import Testing

/// Stands between the app and the Mac, and stops taking what the app sends once enough has come.
final class StallingRelay: Sendable {
  let port: Int
  private let listener: Int32
  private let target: Int
  private let stall = Mutex<Int?>(nil)
  private let isSlow = Mutex(false)
  private let isSlowBack = Mutex(false)
  private let pace = DispatchSemaphore(value: 0)
  private let resumed = DispatchSemaphore(value: 0)
  private let stalled = DispatchSemaphore(value: 0)

  init(to target: Int) throws {
    self.target = target
    listener = socket(AF_INET, SOCK_STREAM, 0)
    var buffer: Int32 = 16_384
    setsockopt(listener, SOL_SOCKET, SO_RCVBUF, &buffer, socklen_t(MemoryLayout<Int32>.size))
    var address = Self.address(0)
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let listener = listener
    let isBound = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0
      }
    }
    try #require(isBound)
    port = Int(UInt16(bigEndian: address.sin_port))
    Thread.detachNewThread { self.serve() }
  }

  func stall(after bytes: Int) { stall.withLock { $0 = bytes } }

  /// Takes at most 16 KB from the app every tenth of a second. The app hears of it in steps of 64 KB, and up to
  /// 128 KB are still on their way when it has heard of everything: a limit under test needs 2 seconds.
  func slowDown() { isSlow.withLock { $0 = true } }

  /// Brings the app at most 16 KB every tenth of a second.
  func slowDownTheMac() { isSlowBack.withLock { $0 = true } }

  func waitUntilStalled() async -> Bool {
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        continuation.resume(returning: self.stalled.wait(timeout: .now() + 20) == .success)
      }
    }
  }

  func resume() { resumed.signal() }

  private func serve() {
    let app = accept(listener, nil, nil)
    close(listener)
    let mac = socket(AF_INET, SOCK_STREAM, 0)
    for end in [app, mac] {
      var isOn: Int32 = 1
      setsockopt(end, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
    }
    var address = Self.address(UInt16(target))
    _ = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(mac, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    let down = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      Self.copy(from: mac, to: app) { _ in
        if self.isSlowBack.withLock({ $0 }) { _ = self.pace.wait(timeout: .now() + 0.1) }
      }
      down.signal()
    }
    Self.copy(from: app, to: mac) { self.pauseIfDue($0) }
    down.wait()
    close(app)
    close(mac)
  }

  private func pauseIfDue(_ count: Int) {
    if isSlow.withLock({ $0 }) { _ = pace.wait(timeout: .now() + 0.1) }
    let isDue = stall.withLock { stall in
      guard let left = stall else { return false }
      stall = left > count ? left - count : nil
      return stall == nil
    }
    guard isDue else { return }
    stalled.signal()
    resumed.wait()
  }

  private static func copy(from source: Int32, to target: Int32, _ passed: (Int) -> Void) {
    var bytes = [UInt8](repeating: 0, count: 16_384)
    while true {
      let count = read(source, &bytes, bytes.count)
      guard count > 0 else { break }
      var sent = 0
      while sent < count {
        let more = bytes[sent..<count].withUnsafeBytes { Darwin.write(target, $0.baseAddress, $0.count) }
        guard more > 0 else { break }
        sent += more
      }
      passed(count)
    }
    shutdown(source, SHUT_RD)
    shutdown(target, SHUT_WR)
  }

  private static func address(_ port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    return address
  }
}
