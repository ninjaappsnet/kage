import Foundation
import SupacodeSettingsShared

/// An empty config folder in which `claude mcp add-json` shows what it makes of settings before an account gets
/// them. It links to the account's settings.json, because that can deny a server.
nonisolated struct ClaudeMCPTrial: Sendable {
  /// Kage's own folder in the user's temporary folder. Only one sync runs at a time, so what is in it is left over.
  static var parent: URL {
    FileManager.default.temporaryDirectory
      .appending(path: "\(Bundle.main.bundleIdentifier ?? "kage").mcp-trial", directoryHint: .isDirectory)
  }

  var parent = Self.parent

  func sweep() {
    try? FileManager.default.removeItem(at: parent)
  }

  /// - Parameter add: runs `mcp add-json` as that account; false when claude refuses.
  func run(
    _ name: String, for account: ClaudeAccount, add: (ClaudeAccount) async throws -> Bool
  ) async throws -> JSONValue? {
    sweep()
    defer { sweep() }
    let folder = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let settings = (account.configDirectoryURL ?? ClaudeAccount.hubDirectory()).appending(path: "settings.json")
    if FileManager.default.fileExists(atPath: settings.path(percentEncoded: false)) {
      try FileManager.default.createSymbolicLink(
        at: folder.appending(path: "settings.json"), withDestinationURL: settings)
    }
    var path = folder.path(percentEncoded: false)
    while path.hasSuffix("/") { path.removeLast() }
    let trial = ClaudeAccount(id: "trial", name: account.name, configDirectoryPath: path)
    guard try await add(trial) else { return nil }
    return try ClaudeMCPServerSync.readServers(globalStateURL: trial.globalStateURL())?[name]
  }
}
