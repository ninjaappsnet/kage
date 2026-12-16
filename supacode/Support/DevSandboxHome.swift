import Foundation
import SupacodeSettingsShared

private nonisolated let devSandboxLogger = SupaLogger("DevSandbox")

/// Keeps the dev sandbox (`scripts/dev-sandbox-app.sh`) out of the real home
/// folder: a sandbox whose home lookups don't resolve to its own home exits
/// before anything reads or writes there. Debug builds only.
nonisolated enum DevSandboxHome {
  static let homeEnvironmentKey = "KAGE_SANDBOX_HOME"
  static let bundleIdentifier = "net.ninjaapps.kage.devsandbox"

  /// Why this process must not run, or nil when it may.
  static func problem(environment: [String: String], bundleIdentifier: String?, home: URL) -> String? {
    let expected = environment[homeEnvironmentKey].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
    guard expected != nil || bundleIdentifier == Self.bundleIdentifier else { return nil }
    guard let expected else {
      return "The sandbox was started without its own home; use scripts/dev-sandbox-app.sh launch."
    }
    guard expected.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path else {
      return "The sandbox's home is \(home.path), not \(expected.path)."
    }
    return nil
  }

  static func exitUnlessIsolated() {
    #if DEBUG
      guard
        let problem = problem(
          environment: ProcessInfo.processInfo.environment,
          bundleIdentifier: Bundle.main.bundleIdentifier,
          home: FileManager.default.homeDirectoryForCurrentUser
        )
      else { return }
      devSandboxLogger.error(problem)
      exit(78)
    #endif
  }
}
