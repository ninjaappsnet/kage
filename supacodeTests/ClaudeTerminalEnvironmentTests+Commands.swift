import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import supacode

extension ClaudeTerminalEnvironmentTests {
  private struct Hooks: Decodable, Equatable {
    struct Entry: Decodable, Equatable {
      var matcher: String
      var hooks: [Hook]
    }
    struct Hook: Decodable, Equatable {
      var type: String
      var command: String
      var timeout: Int
    }
    var hooks: [String: [Entry]]
  }

  private static func hooks(in folder: ClaudeAnswersFolder) throws -> Hooks {
    try JSONDecoder().decode(
      Hooks.self, from: Data(contentsOf: folder.root.appending(path: "hooks/hooks.json", directoryHint: .notDirectory)))
  }

  @Test func theFolderNamesAToolOnlyWhileItsSwitchIsOn() throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    let template = try JSONDecoder().decode(Hooks.self, from: place.template("hooks/hooks.json"))
    let hook = try #require(template.hooks["PermissionRequest"]?.first?.hooks)
    for tools in [["Bash", "Monitor"], ["AskUserQuestion", "Bash", "Monitor"], ["AskUserQuestion"]] {
      try folder.follow(isOn: tools.contains("AskUserQuestion"), allowsCommands: tools.contains("Bash"))
      let hooks = try Self.hooks(in: folder)
      #expect(hooks.hooks == ["PermissionRequest": tools.map { Hooks.Entry(matcher: $0, hooks: hook) }])
    }
    try folder.follow(isOn: false, allowsCommands: false)
    #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode"])
  }

  @Test func eitherSwitchGivesNewTerminalsTheFolder() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.answersClaudeFromDevices) var answers
      @Shared(.allowsClaudesCommandsFromDevices) var allows
      #expect(!allows)
      $allows.withLock { $0 = true }
      #expect(!answers)
      let set = ClaudeAnswersPlugin.variables(isLocal: true, over: ["CLAUDE_CODE_PLUGIN_DIRS": "/mine"])
      #expect(set == ["CLAUDE_CODE_PLUGIN_DIRS": "/mine:" + ClaudeAnswersPlugin.folder])
      $allows.withLock { $0 = false }
      #expect(ClaudeAnswersPlugin.variables(isLocal: true, over: [:]).isEmpty)
    }
  }
}
