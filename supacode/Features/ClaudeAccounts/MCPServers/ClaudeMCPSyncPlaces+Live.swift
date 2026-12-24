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
    let records = ClaudePrivateFile<ClaudeMCPSyncRecord>(url: SupacodePaths.claudeMCPServersFileURL)
    let removed = ClaudePrivateFile<ClaudeMCPRemovedServers>(url: SupacodePaths.claudeMCPRemovedFileURL)
    self.init(
      read: client.readMCPServers,
      add: client.addMCPServer,
      remove: client.removeMCPServer,
      record: { try records.load() },
      saveRecord: { try records.save($0) },
      removed: { try removed.load() ?? ClaudeMCPRemovedServers() },
      saveRemoved: { try removed.save($0) },
      syncedSet: { file.wrappedValue.mcpServersBaseline },
      saveSyncedSet: { servers in file.withLock { $0.mcpServersBaseline = servers } }
    )
  }
}
