import ConcurrencyExtras
import Foundation
import Network
import Testing

@testable import supacode

/// Stands in for Apple's server on 127.0.0.1 and keeps every byte it gets.
nonisolated final class AppleStandIn: Sendable {
  nonisolated struct Call: Sendable {
    var path: String
    var headers: [String: String]
    var body: Data
  }

  private let listener: NWListener
  private let raw = LockIsolated(Data())
  private let kept = LockIsolated<[Call]>([])
  private let answer = LockIsolated<String>("HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n")

  var calls: [Call] { kept.value }
  var everything: Data { raw.value }

  static func start() async throws -> AppleStandIn {
    let standIn = try AppleStandIn()
    let ready = AsyncStream<Void>.makeStream()
    standIn.listener.stateUpdateHandler = { if case .ready = $0 { ready.continuation.finish() } }
    standIn.listener.newConnectionHandler = { [weak standIn] in standIn?.serve($0) }
    standIn.listener.start(queue: .global())
    for await _ in ready.stream {}
    return standIn
  }

  private init() throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
  }

  var url: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")! }

  func answers(_ status: Int, _ headers: [String: String] = [:], body: String = "") {
    let lines = headers.map { "\($0.key): \($0.value)\r\n" }.joined()
    answer.setValue("HTTP/1.1 \(status) X\r\n\(lines)content-length: \(body.utf8.count)\r\n\r\n\(body)")
  }

  func stop() { listener.cancel() }

  private func serve(_ connection: NWConnection) {
    connection.start(queue: .global())
    read(connection, Data())
  }

  private func read(_ connection: NWConnection, _ before: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isDone, _ in
      guard let self else { return }
      raw.withValue { $0 += data ?? Data() }
      let all = before + (data ?? Data())
      guard let call = Self.call(in: all) else {
        if isDone { connection.cancel() } else { read(connection, all) }
        return
      }
      kept.withValue { $0.append(call) }
      connection.send(
        content: Data(answer.value.utf8), contentContext: .finalMessage, isComplete: true,
        completion: .contentProcessed { _ in connection.cancel() })
    }
  }

  private static func call(in data: Data) -> Call? {
    guard let end = data.range(of: Data("\r\n\r\n".utf8)),
      let head = String(data: data[..<end.lowerBound], encoding: .utf8)
    else { return nil }
    let lines = head.components(separatedBy: "\r\n")
    let fields = lines.dropFirst().compactMap { line -> (String, String)? in
      line.firstIndex(of: ":").map {
        (line[..<$0].lowercased(), line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces))
      }
    }
    let headers = Dictionary(fields) { $1 }
    let body = Data(data[end.upperBound...])
    guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }
    let words = lines[0].split(separator: " ")
    return Call(path: words.count > 1 ? String(words[1]) : "", headers: headers, body: body)
  }
}
