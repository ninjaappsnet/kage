import Foundation

nonisolated extension Dispatcher {
  /// Debug builds only: with `KAGE_LAUNCH_MARKER_PATH` set to an absolute path, launching Kage writes
  /// `open -a Kage` to that file instead, so a test sees a command launch Kage without the app starting.
  static func launchWasRecorded(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> Bool {
    #if DEBUG
      guard let marker = environment["KAGE_LAUNCH_MARKER_PATH"], marker.hasPrefix("/") else { return false }
      try Data("open -a Kage\n".utf8).write(to: URL(filePath: marker))
      return true
    #else
      return false
    #endif
  }
}
