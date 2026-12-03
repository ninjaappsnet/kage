import Foundation

/// What a viewing Mac asks of this Kage's tabs through `kage host tab`
/// (socket query `host-tab`). The parameter names are the CLI's
/// (`HostCommand.Tab`); `HostTabRequestTests.CLI` pins both sides.
nonisolated enum HostTabRequest: Equatable, Sendable {
  /// Start the tab's session in the background, the way opening the tab here would.
  case start(worktreeID: String, tabID: UUID)
  /// Close the tab, ending its session, without asking here: the viewer asked.
  case close(worktreeID: String, tabID: UUID)

  static let resource = "host-tab"

  enum Failure: Error, Equatable, Sendable {
    case unknownAction(String)
    case missing(String)
    case invalidTabID(String)
    case worktreeNotFound(String)
    case tabNotFound(String)
    case didNotStart

    var message: String {
      switch self {
      case .unknownAction(let action): "Unknown tab action \"\(action)\"."
      case .missing(let field): "Missing \(field)."
      case .invalidTabID(let value): "\(value) is not a tab UUID."
      case .worktreeNotFound(let worktreeID): "Worktree not found: \(worktreeID)"
      case .tabNotFound(let tabID): "Tab not found: \(tabID)"
      case .didNotStart: "The tab's session didn't start."
      }
    }
  }

  /// What applying the request does to this Kage's layout; nil when nothing.
  enum Effect: Equatable, Sendable {
    case wake(TabID)
    case destroy(TabID)
  }

  var worktreeID: String {
    switch self {
    case .start(let worktreeID, _), .close(let worktreeID, _): worktreeID
    }
  }

  var tabID: UUID {
    switch self {
    case .start(_, let tabID), .close(_, let tabID): tabID
    }
  }

  static func parse(_ params: [String: String]) -> Result<Self, Failure> {
    func field(_ name: String) -> Result<String, Failure> {
      guard let value = params[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
        return .failure(.missing(name))
      }
      return .success(value)
    }
    let make: (String, UUID) -> Self
    switch params["action"] ?? "" {
    case "start": make = { .start(worktreeID: $0, tabID: $1) }
    case "close": make = { .close(worktreeID: $0, tabID: $1) }
    case let action: return .failure(.unknownAction(action))
    }
    return field("worktreeID").flatMap { encoded in
      field("tabID").flatMap { raw in
        guard let tabID = UUID(uuidString: raw) else { return .failure(.invalidTabID(raw)) }
        return .success(make(encoded.removingPercentEncoding ?? encoded, tabID))
      }
    }
  }

  func effect(isSessionRunning: Bool) -> Effect? {
    switch self {
    case .start(_, let tabID): isSessionRunning ? nil : .wake(TabID(rawValue: tabID))
    case .close(_, let tabID): .destroy(TabID(rawValue: tabID))
    }
  }
}

/// Whether a tab's zmx session exists on this Mac: its socket is in zmx's directory.
nonisolated enum HostTabSessions {
  static func socketPath(surfaceID: UUID, env: [String: String] = ProcessInfo.processInfo.environment) -> String {
    ZmxSocketBudget.socketDir(env: env) + "/" + ZmxSessionID.make(surfaceID: surfaceID)
  }

  static func isRunning(surfaceID: UUID, env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
    FileManager.default.fileExists(atPath: socketPath(surfaceID: surfaceID, env: env))
  }
}
