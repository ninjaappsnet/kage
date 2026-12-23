import Combine
import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import supacode

extension ClaudeTerminalEnvironmentTests {
  private struct Hooks: Decodable {
    struct Entry: Decodable { var matcher: String }
    var hooks: [String: [Entry]]
  }

  @Test(arguments: 0..<8) func theFolderNamesTheToolsOfTheSwitchesThatAreOn(_ switches: Int) throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    let (questions, commands, changes) = (switches & 1 != 0, switches & 2 != 0, switches & 4 != 0)
    try folder.follow(isOn: true, allowsCommands: true, allowsChanges: true)
    try folder.follow(isOn: questions, allowsCommands: commands, allowsChanges: changes)
    guard switches != 0 else {
      #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode"])
      return
    }
    let file = folder.root.appending(path: "hooks/hooks.json", directoryHint: .notDirectory)
    let hooks = try JSONDecoder().decode(Hooks.self, from: Data(contentsOf: file))
    let tools =
      (questions ? ["AskUserQuestion"] : []) + (commands ? ["Bash", "Monitor"] : [])
      + (changes ? ["Edit", "Write"] : [])
    #expect(hooks.hooks.keys.sorted() == ["PermissionRequest"])
    #expect(hooks.hooks["PermissionRequest"]?.map(\.matcher) == tools)
  }

  private static func hookedTools(in folder: ClaudeAnswersFolder) throws -> [String]? {
    let file = folder.root.appending(path: "hooks/hooks.json", directoryHint: .notDirectory)
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
    return try JSONDecoder().decode(Hooks.self, from: Data(contentsOf: file)).hooks["PermissionRequest"]?.map(\.matcher)
  }

  @MainActor
  @Test(arguments: [["AskUserQuestion"], ["Bash", "Monitor"], ["Edit", "Write"]])
  func theFolderFollowsEachSwitchWhileKageRuns(_ tools: [String]) async throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      @Shared(.answersClaudeFromDevices) var answers
      @Shared(.allowsClaudesCommandsFromDevices) var commands
      @Shared(.allowsClaudesChangesFromDevices) var changes
      let theSwitch = tools.contains("Edit") ? $changes : tools.contains("Bash") ? $commands : $answers
      let following = ClaudeAnswersFolderSync.followTheSwitches(in: folder)
      defer { following.cancel() }
      try await ClaudeHookBench.pause(0.2)
      #expect(try Self.hookedTools(in: folder) == nil)
      for (isOn, expected) in [(true, tools), (false, nil)] {
        theSwitch.withLock { $0 = isOn }
        for _ in 0..<100 where try Self.hookedTools(in: folder) != expected {
          try await ClaudeHookBench.pause(0.05)
        }
        #expect(try Self.hookedTools(in: folder) == expected)
      }
    }
  }

  @Test func theChangesSwitchAloneGivesNewTerminalsTheFolder() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.allowsClaudesChangesFromDevices) var allows
      #expect(!allows)
      #expect(ClaudeAnswersPlugin.variables(isLocal: true, over: [:]).isEmpty)
      $allows.withLock { $0 = true }
      let set = ClaudeAnswersPlugin.variables(isLocal: true, over: [:])
      #expect(set[ClaudeAnswersPlugin.variable]?.hasSuffix(ClaudeAnswersPlugin.folder) == true)
      #expect(ClaudeAnswersPlugin.variables(isLocal: false, over: [:]).isEmpty)
    }
  }
}
