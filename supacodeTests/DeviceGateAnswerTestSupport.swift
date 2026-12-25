import ConcurrencyExtras
import Darwin
import Foundation
import Testing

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
    guard let reply = send(query.rawValue, params, to: path),
      let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any], json["ok"] as? Bool == true
    else { return nil }
    return (json["data"] as? [[String: String]])?.first
  }

  /// All that Kage writes before it hangs up, however long that takes. It answers every query it takes, so nothing at
  /// all means that its server dropped this one.
  static func reply(_ query: String, at path: String, _ params: [String: String] = [:]) async -> Data? {
    await withCheckedContinuation { replied in
      Thread { replied.resume(returning: send(query, params, to: path)) }.start()
    }
  }

  /// Returns once Kage heard everything sent to it before: its server takes one query after the other.
  static func hasHeardAll(at path: String) async -> Bool { await reply(lastWord, at: path)?.isEmpty == false }

  /// Asks on the caller's own thread and holds it, for 10 seconds at most. A test on the main actor that gets a reply
  /// knows that Kage didn't need the main actor for it.
  static func replyMeanwhileHeld(_ message: [String: String], at path: String) -> Data? {
    send(message, to: path, giveUpAfter: 10)
  }

  private static func send(_ query: String, _ params: [String: String], to path: String) -> Data? {
    send(params.merging(["query": query]) { $1 }, to: path)
  }

  private static func send(_ message: [String: String], to path: String, giveUpAfter seconds: Int = 0) -> Data? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    var silence = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &silence, socklen_t(MemoryLayout<timeval>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
    let length = socklen_t(MemoryLayout<sa_family_t>.size + bytes.count)
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) }
    }
    guard connected == 0, let question = try? JSONSerialization.data(withJSONObject: message) else { return nil }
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

/// Claude's requests are kept on the main actor, in tests too, and the gate waits 5 seconds for each answer about them.
/// Tests beside this one can hold the main actor for longer. Then a gate is opened again, as the app does.
extension DeviceGateHost {
  private static let mostGates = 8

  /// The list of Claude's requests that says `word`, or the last one, and all that the gates before it said.
  func openList(
    _ command: String, as device: PairedDevice, until word: String = "\n"
  ) async throws -> (list: DeviceGateStream, before: [String]) {
    var before: [String] = []
    while true {
      let list = try openGate(command, as: device, .view)
      if await list.waits(for: word) { return (list, before) }
      let kageDidNotAnswer = await list.exitStatus() == 69
      guard kageDidNotAnswer, before.count / 2 < Self.mostGates - 1 else { return (list, before) }
      before += [list.errorText, String(bytes: list.bytes, encoding: .utf8) ?? "\(Array(list.bytes))"]
    }
  }

  /// The first line of that list.
  func firstList(_ command: String, as device: PairedDevice) async throws -> Data {
    let (list, before) = try await openList(command, as: device)
    defer { list.stop() }
    return Data(try #require(list.bytes.split(separator: UInt8(ascii: "\n")).first, "\(before) \(list.errorText)"))
  }

  /// Answers a request of Claude's, and with the same tap again when Kage's reply didn't come. That is safe: Kage hands
  /// a request over once and tells the same tap the same again. `error` holds what every gate said.
  func answerClaude(_ line: Data, as device: PairedDevice) async throws -> DeviceGateRun {
    var errors = ""
    var gates = 0
    while true {
      let gate = try openGate("kage1 answer \(DeviceGateHost.session)", as: device, .typing)
      defer { gate.stop() }
      try gate.send(line)
      try gate.closeInput()
      _ = await gate.waits { false }
      let status = try #require(await gate.exitStatus())
      let error = gate.errorText
      (errors, gates) = (errors + error, gates + 1)
      let kageDidNotReply = status == 77 && error == DeviceGateRefusal.failed.message + "\n"
      guard kageDidNotReply, gates < Self.mostGates else {
        return DeviceGateRun(status: status, output: String(bytes: gate.bytes, encoding: .utf8) ?? "", error: errors)
      }
    }
  }
}
