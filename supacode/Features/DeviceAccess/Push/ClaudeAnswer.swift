import Dependencies
import Foundation

/// The beginning of what Claude said in the turn that just ended.
nonisolated enum ClaudeAnswer {
  static let farthest: Int64 = 1 << 20

  /// Nil while the last row isn't Claude's text: it comes about 0.1 s after Claude reports the end of its turn.
  static func beginning(in rows: Data) -> String? {
    var answer: String?
    for row in rows.split(separator: UInt8(ascii: "\n")).reversed() {
      guard let json = ClaudeJSON.object(Data(row)) else { return nil }
      guard json["isSidechain"] as? Bool != true else { continue }
      switch json["type"] as? String {
      case "user": return answer
      case "attachment" where (json["attachment"] as? [String: Any])?["type"] as? String == "queued_command":
        return answer
      case "assistant":
        for entry in ClaudeConversation.entries(of: Data(row), at: 0).reversed() {
          guard case .assistant(let text) = entry.kind else { return answer }
          answer = text
        }
      default: continue
      }
    }
    return answer
  }

  static func beginning(of claude: ClaudeProcess) -> String? {
    guard let session = claude.sessionID,
      case .file(let file) = ClaudeConversationFolder(projects: claude.folder + "/projects").conversation(session),
      let size = file.stamp?.size
    else { return nil }
    let newline = UInt8(ascii: "\n")
    let start = max(0, size - farthest)
    let read = file.read(start..<size)
    let rows = read[..<(read.lastIndex(of: newline).map { $0 + 1 } ?? read.startIndex)]
    return beginning(in: Data(start == 0 ? rows : rows.drop { $0 != newline }))
  }

  /// Looks until the text is there or the caller stops waiting. Off the main actor: the search reads every process.
  @concurrent
  static func wait(
    for claude: @Sendable () -> ClaudeProcess?, pause: @Sendable () async throws -> Void
  ) async -> String? {
    var found: ClaudeProcess?
    while !Task.isCancelled {
      found = found ?? claude()
      if let text = found.flatMap(beginning(of:)) { return text }
      guard (try? await pause()) != nil else { return nil }
    }
    return nil
  }
}

nonisolated struct ClaudeAnswerClient: Sendable {
  var beginning: @Sendable (_ surface: UUID) async -> String?
}

nonisolated extension ClaudeAnswerClient: TestDependencyKey {
  static let testValue = ClaudeAnswerClient(beginning: unimplemented("ClaudeAnswerClient.beginning", placeholder: nil))
}

nonisolated extension DependencyValues {
  var claudeAnswerClient: ClaudeAnswerClient {
    get { self[ClaudeAnswerClient.self] }
    set { self[ClaudeAnswerClient.self] = newValue }
  }
}
