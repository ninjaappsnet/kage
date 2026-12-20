import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated enum ClaudeRow {
  static func json(_ value: [String: Any]) -> Data {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    return (data ?? Data()) + Data("\n".utf8)
  }

  static func user(_ content: Any, _ extra: [String: Any] = [:]) -> Data {
    let row: [String: Any] = [
      "type": "user", "isSidechain": false, "message": ["role": "user", "content": content],
    ]
    return json(row.merging(extra) { _, new in new })
  }

  static func assistant(_ blocks: Any, _ extra: [String: Any] = [:]) -> Data {
    let row: [String: Any] = [
      "type": "assistant", "isSidechain": false, "isApiErrorMessage": false, "isVirtual": false,
      "message": ["role": "assistant", "content": blocks],
    ]
    return json(row.merging(extra) { _, new in new })
  }

  static func says(_ text: String) -> Data { assistant([["type": "text", "text": text]]) }

  static func uses(_ id: String, _ name: String, _ input: [String: Any], _ extra: [String: Any] = [:]) -> Data {
    assistant([["type": "tool_use", "id": id, "name": name, "input": input]], extra)
  }

  static func returns(
    _ id: String, _ content: Any, isError: Bool = false, _ extra: [String: Any] = [:]
  ) -> Data {
    user([["type": "tool_result", "tool_use_id": id, "content": content, "is_error": isError]], extra)
  }

  static func queued(_ prompt: Any, origin: String?, isMeta: Bool? = nil) -> Data {
    var attachment: [String: Any] = ["type": "queued_command", "prompt": prompt, "commandMode": "prompt"]
    attachment["origin"] = origin.map { ["kind": $0] }
    attachment["isMeta"] = isMeta
    return json(["type": "attachment", "attachment": attachment])
  }

  static let bookkeeping = json(["type": "permission-mode", "permissionMode": "default"])
  static let future = json(["type": "row-of-a-later-version", "body": "x"])
  static func futureMessage(_ more: [String: Any] = [:]) -> Data {
    json(["type": "assistant-of-a-later-version", "message": ["content": "x"]].merging(more) { $1 })
  }

  static func entries(_ row: Data, at offset: Int64 = 0) -> [DeviceChatEntry] {
    ClaudeConversation.entries(of: row.dropLast(), at: offset)
  }

  static func kinds(_ row: Data) -> [DeviceChatEntry.Kind] { entries(row).map(\.kind) }
}

nonisolated extension ClaudeConversation {
  static func names(in row: Data, at offset: Int64, home: String) -> [String: [ClaudeNamedPath]] {
    entries(of: row, at: offset, home: home).reduce(into: [:]) { $0[$1.id] = $1.names }
  }
}

nonisolated extension DeviceChatFollower {
  init(limits: ClaudeConversationReader.Limits = .init(), lastRow: DeviceChatLastRow? = nil) {
    self.init(home: ConversationFixture.home, limits: limits, lastRow: lastRow)
  }
}

nonisolated final class ConversationFixture: Sendable {
  static let home = "/Users/ada"

  let folder: URL
  let url: URL

  init(_ rows: Data...) throws {
    folder = URL(filePath: "/tmp/kgc-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    url = folder.appending(path: "conversation.jsonl")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try rows.reduce(Data(), +).write(to: url)
  }

  deinit { try? FileManager.default.removeItem(at: folder) }

  func append(_ data: Data) throws {
    let file = try FileHandle(forWritingTo: url)
    try file.seekToEnd()
    try file.write(contentsOf: data)
    try file.close()
  }

  func truncate(to size: Int) throws {
    try #require(Darwin.truncate(url.path(percentEncoded: false), off_t(size)) == 0)
  }

  func replace(with data: Data) throws { try data.write(to: url, options: .atomic) }

  var data: Data { FileManager.default.contents(atPath: url.path(percentEncoded: false)) ?? Data() }

  func open(beforeEachCall: @escaping @Sendable () -> Void = {}) throws -> ClaudeConversationFile {
    let descriptor = Darwin.open(url.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
    return try #require(ClaudeConversationFile(descriptor: descriptor, beforeEachCall: beforeEachCall))
  }

  func reader(_ limits: ClaudeConversationReader.Limits = .init(), chunk: Int64 = 256 << 10) throws
    -> ClaudeConversationReader
  {
    var limits = limits
    limits.chunk = chunk
    return ClaudeConversationReader(file: try open(), home: Self.home, limits: limits)
  }

  var size: Int64 { Int64(data.count) }
}

nonisolated enum WholeConversation {
  struct Row {
    var from: Int64
    var upTo: Int64
    var entries: [DeviceChatEntry]
  }

  static func rows(_ data: Data) -> [Row] {
    var rows: [Row] = []
    var start = 0
    let bytes = [UInt8](data)
    for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "\n") {
      let entries = ClaudeConversation.entries(
        of: Data(bytes[start..<index]), at: Int64(start), home: ConversationFixture.home)
      rows.append(Row(from: Int64(start), upTo: Int64(index + 1), entries: entries))
      start = index + 1
    }
    return rows
  }

  static func entries(_ data: Data, from: Int64 = 0, upTo: Int64 = .max) -> [DeviceChatEntry] {
    rows(data).filter { $0.from >= from && $0.upTo <= upTo }.flatMap(\.entries)
  }

  static func end(_ data: Data) -> Int64 { rows(data).last?.upTo ?? 0 }
}

nonisolated struct SeededGenerator: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var mixed = state
    mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
    mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
    return mixed ^ (mixed >> 31)
  }
}
