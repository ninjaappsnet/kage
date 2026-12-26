import Dependencies
import Foundation
import Sharing
import SupacodeSettingsShared

nonisolated extension SupacodePaths {
  static var claudeMCPServersFileURL: URL {
    configBaseDirectory.appending(path: "claude-mcp-servers.json", directoryHint: .notDirectory)
  }

  static var claudeMCPRemovedFileURL: URL {
    configBaseDirectory.appending(path: "claude-mcp-removed.json", directoryHint: .notDirectory)
  }
}

nonisolated extension ClaudeMCPRemovedServers {
  static var shownPath: String {
    (SupacodePaths.claudeMCPRemovedFileURL.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
  }
}

nonisolated extension ClaudeMCPSyncPlaces {
  init(client: ClaudeAccountsClient, file: Shared<ClaudeAccountsFile>) {
    let records = ClaudePrivateFile(url: SupacodePaths.claudeMCPServersFileURL, empty: ClaudeMCPSyncRecord())
    let removed = ClaudePrivateFile(url: SupacodePaths.claudeMCPRemovedFileURL, empty: ClaudeMCPRemovedServers())
    self.init(
      isReachable: client.isConfigFolderReachable,
      read: client.readMCPServers,
      trial: client.tryMCPServer,
      add: client.addMCPServer,
      remove: client.removeMCPServer,
      record: { try records.load() },
      saveRecord: { try records.save($0) },
      removed: { try removed.load() ?? ClaudeMCPRemovedServers() },
      saveRemoved: { try removed.save($0) },
      dropExpiredAside: { date in
        try records.dropExpiredAside(on: date)
        try removed.dropExpiredAside(on: date)
      },
      olderKagesSet: { file.wrappedValue.mcpServersBaseline },
      clearOlderKagesSet: {
        file.withLock { $0.mcpServersBaseline = nil }
        try await file.save()
      }
    )
  }
}
