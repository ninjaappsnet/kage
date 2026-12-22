import Foundation

/// What Claude Code writes about a running process in `<config dir>/sessions/<pid>.json`. It is
/// undocumented, so a file that is not exactly this process's is no answer at all.
nonisolated struct ClaudeSessionFile: Equatable, Sendable {
  nonisolated enum Status: String, Sendable {
    case idle
    case busy
    case waiting
  }

  var sessionID: String
  var startedAt: Date?
  var status: Status?

  init?(_ data: Data, pid: pid_t) {
    struct Wire: Decodable {
      var pid: Int?
      var sessionId: String?
    }
    struct Start: Decodable {
      var startedAt: Double
    }
    struct State: Decodable {
      var status: String
    }
    guard let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.pid == Int(pid),
      let sessionID = wire.sessionId, Self.isSessionID(sessionID)
    else { return nil }
    self.sessionID = sessionID
    startedAt = (try? JSONDecoder().decode(Start.self, from: data)).map {
      Date(timeIntervalSince1970: $0.startedAt / 1000)
    }
    status = (try? JSONDecoder().decode(State.self, from: data)).flatMap { Status(rawValue: $0.status) }
  }

  static func isSessionID(_ text: String) -> Bool { UUID(uuidString: text)?.uuidString == text.uppercased() }
}
