import Foundation
import Testing

@testable import KageMobileKit

/// A made-up Claude Code that takes keys in the terminal of a real zmx session, started by talking-claude.py. What is
/// sent to it becomes a row of its conversation.
@MainActor
final class TalkingClaude {
  private struct Ask: Encodable {
    var session: String
    var conversation: String
    var other: String
    var told: [String]
    /// What was said before, each as who said it and the words.
    var rows: [[String]]
  }

  private struct Answer: Decodable {
    var pid: Int?
    var folder: String?
    var problem: String?
  }

  let tab: String
  let session: String
  let conversation: String
  private let bench: URL
  private let folder: URL
  private let name: String
  private let pid: Int?

  nonisolated deinit {}

  /// `after` is what the person wrote in its conversation before.
  init(after written: String? = nil, told: String...) async throws {
    (tab, name) = (UUID().uuidString, UUID().uuidString)
    session = "supa-" + tab.lowercased()
    conversation = UUID().uuidString.lowercased()
    bench = try KageE2E().folder
    let ask = Ask(
      session: session, conversation: conversation, other: UUID().uuidString.lowercased(), told: told,
      rows: written.map { [["user", $0]] } ?? [])
    let part = bench.appending(path: name + ".talk-part")
    try JSONEncoder().encode(ask).write(to: part)
    try FileManager.default.moveItem(at: part, to: bench.appending(path: name + ".talk-ask"))
    (folder, pid) = try await Self.answer(to: name, in: bench)
    let agent = MacTab.Agent(kind: "claude", activity: "idle", processID: pid)
    try LiveSession.showTab(
      MacTab(
        id: tab, title: "talks", surfaceID: tab, zmxSession: session, isSessionRunning: true, agents: [agent]),
      in: bench)
  }

  /// The one the made-up Kage started in a tab it opened for a device.
  init(startedIn tab: String) async throws {
    (self.tab, name, session) = (tab, tab, "supa-" + tab.lowercased())
    conversation = tab.lowercased()
    bench = try KageE2E().folder
    (folder, pid) = try await Self.answer(to: name, in: bench)
  }

  private static func answer(to name: String, in bench: URL) async throws -> (folder: URL, pid: Int?) {
    let file = bench.appending(path: name + ".talk-answer")
    let answered = await FileWatch.until(bench, within: 60) { FileManager.default.fileExists(atPath: file.path) }
    try #require(answered, "talking-claude.py didn't answer within 60 s")
    let answer = try JSONDecoder().decode(Answer.self, from: Data(contentsOf: file))
    let folder = URL(filePath: try #require(answer.folder, "\(answer.problem ?? "")"), directoryHint: .isDirectory)
    return (folder, answer.pid)
  }

  /// Writes its state file, as Claude Code does.
  func becomes(_ status: String) throws {
    let pid = try #require(pid)
    let startedAt = Int64(Date.now.timeIntervalSince1970 * 1000)
    let state = #"""
      {"pid":\#(pid),"sessionId":"\#(tab.lowercased())","startedAt":\#(startedAt),"status":"\#(status)"}
      """#
    let sessions = bench.appending(path: "h/.claude/sessions")
    try Data(state.utf8).write(to: sessions.appending(path: "\(pid).json"), options: .atomic)
  }

  /// Kage knows that it waits for an answer, and in which words it asked.
  func asks(_ words: String) throws {
    let requests = bench.appending(path: "requests")
    try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true)
    let list = #"{"requests":[],"waiting":{"kind":"permission","words":"\#(words)"}}"#
    try Data(list.utf8).write(to: requests.appending(path: "\(tab).json"), options: .atomic)
  }

  /// What was sent to it, without the spaces around it.
  var messages: [String] { kept("messages").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
  /// Keys and texts a question of its own took.
  var answers: [String] { kept("answers") }
  var commands: [String] { kept("commands") }
  /// Every key and paste it read, as it came.
  var typed: String { kept("reads").joined() }

  func beginsToRead() async -> Bool {
    await FileWatch.until(folder, within: 20) { [file = folder.appending(path: "reads")] in
      FileManager.default.fileExists(atPath: file.path)
    }
  }

  func end() async throws {
    try? FileManager.default.removeItem(at: bench.appending(path: "tabs/\(tab).json"))
    let ended = bench.appending(path: name + ".talk-ended")
    try Data().write(to: bench.appending(path: name + ".talk-end"))
    let isOver = await FileWatch.until(bench, within: 30) { FileManager.default.fileExists(atPath: ended.path) }
    try #require(isOver, "talking-claude.py didn't end Claude within 30 s")
  }

  private func kept(_ name: String) -> [String] {
    let text = (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
    return text.split(separator: "\n").map { line in
      let bytes = stride(from: 0, to: line.utf8.count, by: 2).compactMap { offset in
        UInt8(line.dropFirst(offset).prefix(2), radix: 16)
      }
      return String(bytes: bytes, encoding: .utf8) ?? "not text"
    }
  }
}
