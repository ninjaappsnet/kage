import Foundation

/// What Claude Code writes about its own state in `<config dir>/sessions/<pid>.json`. It is undocumented, so what
/// can't be read says nothing.
nonisolated struct ClaudeState: Decodable, Equatable, Sendable {
  var status: String
  var waitingFor: String?

  var isWaiting: Bool { status == "waiting" }

  var asksAQuestion: Bool { isWaiting && waitingFor == "input needed" }

  var waiting: ClaudeWaiting.Kind? {
    guard isWaiting else { return nil }
    return switch waitingFor {
    case "input needed": .question
    case "permission prompt": .permission
    default: .other
    }
  }

  static func of(_ claude: pid_t, in folder: String) -> ClaudeState? {
    (try? Data(contentsOf: URL(filePath: folder).appending(path: "sessions/\(claude).json")))
      .flatMap { try? JSONDecoder().decode(ClaudeState.self, from: $0) }
  }
}
