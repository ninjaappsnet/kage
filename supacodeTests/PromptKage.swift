import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// Stands before a test's Kage and answers what a waiting gate asks again and again by itself, on threads of its own:
/// the test's Kage answers on the main actor, and tests beside it can keep that busy for longer than a gate waits.
nonisolated final class PromptKage: Sendable {
  /// What the gate is told of Claude's requests.
  let list = LockIsolated(#"{"requests":[]}"#)
  let heard = LockIsolated<[Data]>([])
  /// The socket of the Kage that answers everything else.
  let kage = LockIsolated("")
  let path: String
  private let folder = URL(filePath: "/tmp/kgp-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
  private let listener: Int32

  init() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    path = folder.appending(path: "pid-\(getpid())").path(percentEncoded: false)
    listener = socket(AF_UNIX, SOCK_STREAM, 0)
    let (listener, list, heard, kage) = (listener, list, heard, kage)
    let isBound = try Self.with(path) { bind(listener, $0, $1) == 0 }
    try #require(isBound && listen(listener, 16) == 0)
    Thread.detachNewThread {
      while true {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        Thread.detachNewThread { Self.answer(client, kage.value, list.value, heard) }
      }
    }
  }

  func stop() {
    close(listener)
    try? FileManager.default.removeItem(at: folder)
  }

  private static func answer(_ client: Int32, _ kage: String, _ list: String, _ heard: LockIsolated<[Data]>) {
    defer { close(client) }
    var noSignal: Int32 = 1
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    let question = readAll(client)
    if !question.isEmpty { heard.withValue { $0.append(question) } }
    let query = (try? JSONSerialization.jsonObject(with: question) as? [String: Any])?["query"] as? String
    if query == ClaudeRequestQuery.list.rawValue {
      let answer: [String: Any] = ["ok": true, "data": [["json": list]]]
      _ = DeviceSessionWatch.write((try? JSONSerialization.data(withJSONObject: answer)) ?? Data(), to: client)
      return
    }
    guard let server = DeviceSessionWatch.connect(kage) else { return }
    defer { close(server) }
    guard DeviceSessionWatch.write(question, to: server) else { return }
    shutdown(server, SHUT_WR)
    _ = DeviceSessionWatch.write(readAll(server), to: client)
  }

  private static func readAll(_ descriptor: Int32) -> Data {
    var all = Data()
    while let data = DeviceSessionWatch.read(descriptor), !data.isEmpty { all += data }
    return all
  }

  private static func with(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Bool) throws -> Bool {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyMemory(from: $0) } }
    return withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
  }
}
