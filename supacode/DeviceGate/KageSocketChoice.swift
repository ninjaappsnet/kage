import Foundation

/// Picks the Kage socket a command talks to, from the socket it was given and, unless told to use only that one,
/// the sockets of the Kages that are running.
nonisolated enum KageSocketChoice {
  static let socketPathVariable = "SUPACODE_SOCKET_PATH"
  static let pathOnlyVariable = "KAGE_SOCKET_PATH_ONLY"

  nonisolated enum Failure: LocalizedError, Equatable {
    case notRunning
    case several([String])

    var message: String {
      switch self {
      case .notRunning: "Kage isn't running."
      case .several(let sockets):
        "Multiple Kage instances found. Run inside a Kage terminal or specify SUPACODE_SOCKET_PATH.\n"
          + sockets.joined(separator: "\n")
      }
    }

    var exitStatus: Int32 {
      switch self {
      case .notRunning: 69
      case .several: 1
      }
    }

    var errorDescription: String? { message }
  }

  /// Whether a command may use only the socket it was given.
  static func isPathOnly(_ environment: [String: String]) -> Bool { environment[pathOnlyVariable] == "1" }

  static func socket(
    environment: [String: String],
    isAlive: (String) -> Bool,
    discover: () throws -> [String],
    launch: () throws -> String
  ) throws -> String {
    if let given = environment[socketPathVariable], isAlive(given) { return given }
    if isPathOnly(environment) { throw Failure.notRunning }
    let running = try discover()
    if running.count == 1 { return running[0] }
    if running.count > 1 { throw Failure.several(running) }
    return try launch()
  }
}
