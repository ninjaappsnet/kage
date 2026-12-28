import Foundation

/// What Claude Code writes about its own state in `<config dir>/sessions/<pid>.json`. It is undocumented, so what
/// can't be read says nothing.
nonisolated struct ClaudeState: Decodable, Equatable, Sendable {
  var status: String
  var waitingFor: String?
  /// Since when it has this status, in milliseconds since 1970.
  var statusUpdatedAt: Int64?
  /// The version of this Claude Code, which can be older than the installed one.
  var version: String?

  var isWaiting: Bool { status == "waiting" }

  var waiting: ClaudeWaiting.Kind? {
    guard isWaiting else { return nil }
    return switch waitingFor {
    case "input needed": .question
    case "permission prompt": .permission
    default: .other
    }
  }

  func began(before process: ProcessIdentity) -> Bool {
    let microsecondsInOne: Int64 = 1000
    return statusUpdatedAt.map { $0 <= process.startedAt / microsecondsInOne } ?? false
  }

  static func of(_ claude: pid_t, in folder: String) -> ClaudeState? {
    (try? Data(contentsOf: URL(filePath: folder).appending(path: "sessions/\(claude).json")))
      .flatMap { try? JSONDecoder().decode(ClaudeState.self, from: $0) }
  }
}

nonisolated extension ClaudeState {
  private enum CodingKeys: CodingKey {
    case status
    case waitingFor
    case statusUpdatedAt
    case version
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    status = try values.decode(String.self, forKey: .status)
    waitingFor = try values.decodeIfPresent(String.self, forKey: .waitingFor)
    statusUpdatedAt = try? values.decode(Int64.self, forKey: .statusUpdatedAt)
    version = try? values.decode(String.self, forKey: .version)
  }
}
