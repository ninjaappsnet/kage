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
  }

  private struct Answer: Decodable {
    var pid: Int?
    var folder: String?
    var problem: String?
  }

  let tab = UUID().uuidString
  let session: String
  private let bench: URL
  private let folder: URL
  private let name = UUID().uuidString

  nonisolated deinit {}

  init(told: String...) async throws {
    session = "supa-" + tab.lowercased()
    bench = try KageE2E().folder
    let ask = Ask(
      session: session, conversation: UUID().uuidString.lowercased(), other: UUID().uuidString.lowercased(), told: told)
    let part = bench.appending(path: name + ".talk-part")
    try JSONEncoder().encode(ask).write(to: part)
    try FileManager.default.moveItem(at: part, to: bench.appending(path: name + ".talk-ask"))
    let file = bench.appending(path: name + ".talk-answer")
    let answered = await FileWatch.until(bench, within: 60) { FileManager.default.fileExists(atPath: file.path) }
    try #require(answered, "talking-claude.py didn't answer within 60 s")
    let answer = try JSONDecoder().decode(Answer.self, from: Data(contentsOf: file))
    folder = URL(filePath: try #require(answer.folder, "\(answer.problem ?? "")"), directoryHint: .isDirectory)
    let agent = MacTab.Agent(kind: "claude", activity: "idle", processID: answer.pid)
    try LiveSession.showTab(
      MacTab(
        id: tab, title: "talks", surfaceID: tab, zmxSession: session, isSessionRunning: true, agents: [agent]),
      in: bench)
  }

  /// What was sent to it, without the spaces around it.
  var messages: [String] { kept("messages").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
  /// Keys and texts a question of its own took.
  var answers: [String] { kept("answers") }
  var commands: [String] { kept("commands") }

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
