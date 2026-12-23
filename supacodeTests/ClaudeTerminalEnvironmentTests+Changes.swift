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
