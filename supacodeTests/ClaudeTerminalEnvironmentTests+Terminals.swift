import ComposableArchitecture
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
extension ClaudeTerminalEnvironmentTests {
  @Test func onlyTerminalsOfThisMacAreGivenTheFolder() throws {
    let folder = try #require(ClaudeAnswersPlugin.folder)
    let url = URL(filePath: "/tmp/repo/wt")
    let local = Worktree(
      id: WorktreeID("/tmp/repo/wt"), name: "wt", detail: "", workingDirectory: url, repositoryRootURL: url)
    let remote = Worktree(
      location: .remote(RemoteHost(alias: "devbox"), workingDirectory: "/srv/wt", repositoryRoot: "/srv"),
      kind: .git, name: "wt", detail: "")
    let set = ["CLAUDE_CODE_PLUGIN_DIRS": "/mine", "CLAUDE_CONFIG_DIR": "/account"]
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.answersClaudeFromDevices) var isOn
      #expect(set.withClaudeAnswers(in: local) == set)
      $isOn.withLock { $0 = true }
      let expected = ["CLAUDE_CODE_PLUGIN_DIRS": "/mine:" + folder, "CLAUDE_CONFIG_DIR": "/account"]
      #expect(set.withClaudeAnswers(in: local) == expected)
      #expect(set.withClaudeAnswers(in: remote) == set)
      #expect(set.withClaudeAnswers(in: nil) == set)
    }
  }
}
