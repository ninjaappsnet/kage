import Darwin
import Foundation

nonisolated extension SocketDiscovery {
  static let directoryVariable = "KAGE_SOCKET_DIRECTORY"

  /// The folder the running Kages put their sockets in: `$KAGE_SOCKET_DIRECTORY` when set, else
  /// `/tmp/supacode-<uid>`.
  static var socketDirectory: String {
    if let directory = ProcessInfo.processInfo.environment[directoryVariable], !directory.isEmpty {
      return directory
    }
    return "/tmp/supacode-\(getuid())"
  }
}
