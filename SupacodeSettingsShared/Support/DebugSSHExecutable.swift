import Foundation

/// The `ssh` this process runs. A sandbox in a Debug build can name a stand-in
/// (`KAGE_SSH_EXECUTABLE_OVERRIDE`), so checking the remote UI needs no real host.
public nonisolated enum DebugSSHExecutable {
  static let overrideEnvironmentKey = "KAGE_SSH_EXECUTABLE_OVERRIDE"
  static let sandboxEnvironmentKey = "KAGE_SANDBOX_HOME"
  static let standard = "/usr/bin/ssh"

  public static let path = path(environment: ProcessInfo.processInfo.environment)

  static func path(environment: [String: String]) -> String {
    #if DEBUG
      if environment[sandboxEnvironmentKey] != nil, let override = environment[overrideEnvironmentKey],
        override.hasPrefix("/")
      {
        return override
      }
    #endif
    return standard
  }
}
