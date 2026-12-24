import ConcurrencyExtras
import Darwin
import Foundation

@testable import supacode

nonisolated final class GateHandlerRun: Sendable {
  typealias Work = @Sendable (_ input: Int32, _ output: Int32) throws -> ClaudeAnswerReply?

  let lines = LockIsolated<[Data]>([])
  private let input: FileHandle
  private let ends: [FileHandle]
  private let writer = DispatchQueue(label: "GateHandlerRun.writer")
  private let arrived: AsyncStream<Void>
  private let ended: AsyncStream<Result<ClaudeAnswerReply?, DeviceGateRefusal>>

  init(_ work: @escaping Work) {
    let (arrived, arrive) = AsyncStream<Void>.makeStream()
    let (ended, end) = AsyncStream<Result<ClaudeAnswerReply?, DeviceGateRefusal>>.makeStream()
    let (toGate, fromGate) = (Pipe(), Pipe())
    (self.arrived, self.ended, input) = (arrived, ended, toGate.fileHandleForWriting)
    ends = [toGate.fileHandleForReading, fromGate.fileHandleForWriting, fromGate.fileHandleForReading]
    for end in [toGate.fileHandleForWriting, fromGate.fileHandleForWriting] {
      _ = fcntl(end.fileDescriptor, F_SETNOSIGPIPE, 1)
    }
    let (gateReads, gateWrites, output, lines) = (
      toGate.fileHandleForReading, fromGate.fileHandleForWriting, fromGate.fileHandleForReading, lines
    )
    Thread {
      let result = Result { try work(gateReads.fileDescriptor, gateWrites.fileDescriptor) }
        .mapError { $0 as? DeviceGateRefusal ?? .unknownAction }
      try? gateWrites.close()
      end.yield(result)
      end.finish()
    }.start()
    Thread {
      var pending = Data()
      while true {
        let chunk = output.availableData
        if chunk.isEmpty { break }
        pending.append(chunk)
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
          let line = Data(pending[pending.startIndex..<end])
          lines.withValue { $0.append(line) }
          pending = Data(pending[pending.index(after: end)...])
          arrive.yield()
        }
      }
      let rest = pending
      if !rest.isEmpty { lines.withValue { $0.append(rest) } }
      arrive.finish()
    }.start()
  }

  func send(_ data: Data) { writer.async { [input] in try? input.write(contentsOf: data) } }

  func closeInput() { writer.async { [input] in try? input.close() } }

  func waits(for count: Int) async -> Bool {
    if lines.value.count >= count { return true }
    for await _ in arrived where lines.value.count >= count { return true }
    return lines.value.count >= count
  }

  func result() async -> Result<ClaudeAnswerReply?, DeviceGateRefusal>? {
    for await result in ended { return result }
    return nil
  }
}

nonisolated enum TestKageSocket {
  /// A query that only says that everything before it was heard.
  static let lastWord = "test-last-word"

  static func ask(_ query: ClaudeRequestQuery, at path: String, _ params: [String: String]) -> [String: String]? {
    guard let reply = send(query.rawValue, params, to: path, within: 5),
      let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any], json["ok"] as? Bool == true
    else { return nil }
    return (json["data"] as? [[String: String]])?.first
  }

  /// All that Kage writes before it hangs up, however long that takes. It answers every query it takes, so nothing at
  /// all means that its server dropped this one.
  static func reply(_ query: String, at path: String, _ params: [String: String] = [:]) async -> Data? {
    await withCheckedContinuation { replied in
      Thread { replied.resume(returning: send(query, params, to: path, within: 0)) }.start()
    }
  }

  /// Returns once Kage heard everything sent to it before: its server takes one query after the other.
  static func hasHeardAll(at path: String) async -> Bool { await reply(lastWord, at: path)?.isEmpty == false }

  /// With 0 seconds it waits as long as it takes.
  private static func send(
    _ query: String, _ params: [String: String], to path: String, within seconds: Int
  ) -> Data? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var timeout = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
    let length = socklen_t(MemoryLayout<sa_family_t>.size + bytes.count)
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) }
    }
    guard connected == 0,
      let question = try? JSONSerialization.data(withJSONObject: params.merging(["query": query]) { $1 })
    else { return nil }
    let sent = question.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    guard sent == question.count else { return nil }
    shutdown(descriptor, SHUT_WR)
    var reply = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      guard count >= 0 else { return nil }
      if count == 0 { return reply }
      reply.append(contentsOf: buffer.prefix(count))
    }
  }
}

nonisolated final class FakeWaitingClaude: WaitingClaude, Sendable {
  let running = LockIsolated(true)
  let says = LockIsolated<ClaudeWaiting.Kind?>(nil)

  var isRunning: Bool { running.value }
  var stateSays: ClaudeWaiting.Kind? { says.value }
}
