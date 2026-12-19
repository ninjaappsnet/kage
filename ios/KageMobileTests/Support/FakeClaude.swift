import Foundation
import Testing

@testable import KageMobileKit

/// A made-up Claude Code in a tab of the bench: a process of its own on the Mac, started by claude-bench.py, and the
/// files Claude would write, written by the test.
@MainActor
final class FakeClaude {
  private struct Answer: Decodable {
    var pid: Int
  }

  let session: LiveSession
  let processID: Int
  private let startedAt: Date
  private(set) var conversation = UUID()
  private let config: URL
  private let bench: URL
  private let name = UUID().uuidString

  nonisolated deinit {}

  init() async throws {
    session = try await LiveSession(writing: [Data("a terminal\r\n".utf8)])
    bench = try KageE2E().folder
    config = bench.appending(path: "claude-" + name)
    for folder in ["sessions", "projects/-app"] {
      try FileManager.default.createDirectory(at: config.appending(path: folder), withIntermediateDirectories: true)
    }
    let ask = bench.appending(path: name + ".claude-part")
    try JSONEncoder().encode(["config": config.path, "session": session.name]).write(to: ask)
    try FileManager.default.moveItem(at: ask, to: bench.appending(path: name + ".claude-ask"))
    let answer = bench.appending(path: name + ".claude-answer")
    let answered = await FileWatch.until(bench, within: 30) { FileManager.default.fileExists(atPath: answer.path) }
    try #require(answered, "claude-bench.py didn't answer within 30 s")
    startedAt = .now
    processID = try JSONDecoder().decode(Answer.self, from: Data(contentsOf: answer)).pid
    try tellSession()
    try showTab(.idle)
  }

  enum Activity: String {
    case idle
    case busy
    case awaitingInput
  }

  func showTab(_ activity: Activity) throws {
    try session.showTab(agents: [.init(kind: "claude", activity: activity.rawValue, processID: processID)])
  }

  func write(_ rows: ClaudeRow...) throws { try write(rows) }

  func write(_ rows: [ClaudeRow]) throws { try append(try rows.reduce(Data()) { try $0 + line($1) }) }

  /// Writes the first half of a row and returns what ends it.
  func writeHalf(_ row: ClaudeRow) throws -> () throws -> Void {
    let line = try line(row)
    try append(line.prefix(line.count / 2))
    return { try self.append(line.suffix(line.count - line.count / 2)) }
  }

  /// A rewind: cuts the end of the file off, after the rows given.
  func cut(keeping rows: Int) throws {
    let handle = try FileHandle(forUpdating: file)
    defer { try? handle.close() }
    let data = try handle.readToEnd() ?? Data()
    let ends = data.indices.filter { data[$0] == UInt8(ascii: "\n") }.map { UInt64($0 + 1) }
    try #require(rows > 0 && rows < ends.count)
    try handle.truncate(atOffset: ends[rows - 1])
  }

  func startConversation() throws {
    conversation = UUID()
    try tellSession()
  }

  func resume(_ earlier: UUID) throws {
    conversation = earlier
    try tellSession()
  }

  func end() async throws {
    let ended = bench.appending(path: name + ".claude-ended")
    try Data().write(to: bench.appending(path: name + ".claude-end"))
    let isOver = await FileWatch.until(bench, within: 30) { FileManager.default.fileExists(atPath: ended.path) }
    try #require(isOver, "claude-bench.py didn't end Claude within 30 s")
  }

  private func tellSession() throws {
    let file = config.appending(path: "sessions/\(processID).json")
    let fields: [String: Any] = [
      "pid": processID, "sessionId": conversation.uuidString.lowercased(), "cwd": "/app", "status": "idle",
      "startedAt": Int(startedAt.timeIntervalSince1970 * 1_000),
    ]
    try JSONSerialization.data(withJSONObject: fields).write(to: file, options: .atomic)
  }

  private func line(_ row: ClaudeRow) throws -> Data {
    let common: [String: Any] = [
      "uuid": UUID().uuidString.lowercased(), "sessionId": conversation.uuidString.lowercased(), "isSidechain": false,
      "timestamp": "2026-12-18T10:00:00.000Z", "userType": "external", "cwd": "/app", "version": "2.1.353",
    ]
    let fields = common.merging(row.fields) { _, row in row }
    return try JSONSerialization.data(withJSONObject: fields, options: .withoutEscapingSlashes) + Data("\n".utf8)
  }

  private var file: URL { config.appending(path: "projects/-app/\(conversation.uuidString.lowercased()).jsonl") }

  private func append(_ bytes: Data) throws {
    if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: bytes)
  }
}

/// A row as Claude Code writes it, with made-up content.
struct ClaudeRow {
  var fields: [String: Any]

  static func user(_ text: String) -> ClaudeRow {
    ClaudeRow(fields: ["type": "user", "message": ["role": "user", "content": text], "origin": ["kind": "human"]])
  }

  static func assistant(_ blocks: [[String: Any]]) -> ClaudeRow {
    ClaudeRow(fields: ["type": "assistant", "message": ["role": "assistant", "content": blocks]])
  }

  static func assistant(_ text: String) -> ClaudeRow { assistant([["type": "text", "text": text]]) }

  static func thinking(_ text: String) -> ClaudeRow {
    assistant([["type": "thinking", "thinking": text, "signature": "made up"]])
  }

  static func step(_ id: String, _ name: String, _ input: [String: Any]) -> ClaudeRow {
    assistant([["type": "tool_use", "id": id, "name": name, "input": input]])
  }

  static func result(
    _ id: String, _ output: String, isError: Bool = false, toolUseResult: [String: Any]? = nil
  ) -> ClaudeRow {
    let block: [String: Any] = ["type": "tool_result", "tool_use_id": id, "content": output, "is_error": isError]
    var fields: [String: Any] = ["type": "user", "message": ["role": "user", "content": [block]]]
    fields["toolUseResult"] = toolUseResult
    return ClaudeRow(fields: fields)
  }
}
