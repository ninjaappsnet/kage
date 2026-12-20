import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct ClaudeTerminalEnvironmentTests {
  nonisolated private static let folder = "/Users/someone/.kage/claude-answers"

  private static func variables(
    isOn: Bool = true, isLocal: Bool = true, folder: String? = folder, set: String? = nil
  ) -> [String: String] {
    ClaudeAnswersPlugin.variables(isOn: isOn, isLocal: isLocal, folder: folder, alreadySet: set)
  }

  @Test func theSwitchIsOffUntilItIsTurnedOn() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.answersClaudeFromDevices) var isOn
      #expect(!isOn)
      #expect(ClaudeAnswersPlugin.variables(isLocal: true, over: [:]).isEmpty)
      $isOn.withLock { $0 = true }
      let folder = SupacodePaths.baseDirectory.appending(path: "claude-answers").path(percentEncoded: false)
      #expect(
        ClaudeAnswersPlugin.variables(isLocal: true, over: ["CLAUDE_CODE_PLUGIN_DIRS": "/mine"])
          == ["CLAUDE_CODE_PLUGIN_DIRS": "/mine:" + folder])
    }
  }

  @Test func aNewTerminalIsGivenTheFolderOnlyWhileTheSwitchIsOn() {
    #expect(Self.variables() == ["CLAUDE_CODE_PLUGIN_DIRS": Self.folder])
    #expect(Self.variables(isOn: false).isEmpty)
    #expect(Self.variables(isOn: false, set: "/mine").isEmpty)
    #expect(Self.variables(isLocal: false).isEmpty)
    #expect(Self.variables(folder: nil).isEmpty)
    #expect(Self.variables(folder: "/a:b/ClaudeAnswers").isEmpty)
  }

  @Test(arguments: [
    ("", folder), ("/mine", "/mine:" + folder), ("/mine:/yours", "/mine:/yours:" + folder), (folder, folder),
    (folder + ":/mine", folder + ":/mine"),
  ])
  func aFolderTheUserSetStaysInEffect(_ set: String, _ expected: String) {
    #expect(Self.variables(set: set) == ["CLAUDE_CODE_PLUGIN_DIRS": expected])
  }

  @Test func theFolderInTheAppAsksOnlyAboutQuestions() throws {
    let folder = try TemporaryPlace.template.path(percentEncoded: false)
    let manifest = try Data(contentsOf: URL(filePath: folder).appending(path: ".claude-plugin/plugin.json"))
    #expect((try JSONSerialization.jsonObject(with: manifest) as? [String: Any])?["name"] as? String == "kage-answers")
    let file = try Data(contentsOf: URL(filePath: folder).appending(path: "hooks/hooks.json"))
    let hooks = try #require(
      (try JSONSerialization.jsonObject(with: file) as? [String: Any])?["hooks"] as? [String: Any])
    #expect(hooks.keys.sorted() == ["PermissionRequest"])
    let entries = try #require(hooks["PermissionRequest"] as? [[String: Any]])
    #expect(entries.map { $0["matcher"] as? String } == ["AskUserQuestion"])
    let names = try FileManager.default.subpathsOfDirectory(atPath: folder).filter { $0.contains(".json") }
    #expect(names.sorted() == [".claude-plugin/plugin.json", "hooks/hooks.json"])
  }

  @Test(.timeLimit(.minutes(1))) func theCommandOfTheFolderIsKagesHook() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    try folder.follow(isOn: true)
    let hook = try Self.startCommand(in: folder.root.path(percentEncoded: false), bench)
    defer { hook.stop() }
    let request = try #require(await bench.nextRequest())
    #expect(bench.requests.answer(.red(request.id), tab: ClaudeQuestionSamples.tab) == .sent)
    #expect(await hook.waits(for: #""behavior":"allow""#))
  }

  @Test(.timeLimit(.minutes(1))) func withoutTheAppTheCommandSaysNothing() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder(cli: place.url.appending(path: "Kage.app/Contents/Resources/bin/supacode"))
    try folder.follow(isOn: true)
    let hook = try Self.startCommand(in: folder.root.path(percentEncoded: false), bench)
    #expect(await !hook.waits { !hook.bytes.isEmpty })
    #expect(await hook.exitStatus() == 0)
    #expect(bench.received.value.isEmpty)
  }

  private static func startCommand(in folder: String, _ bench: ClaudeHookBench) throws -> DeviceGateStream {
    struct Hooks: Decodable {
      struct Entry: Decodable { var hooks: [Hook] }
      struct Hook: Decodable { var command: String }
      var hooks: [String: [Entry]]
    }
    let file = try Data(contentsOf: URL(filePath: folder).appending(path: "hooks/hooks.json"))
    let hooks = try JSONDecoder().decode(Hooks.self, from: file)
    let command = try #require(hooks.hooks["PermissionRequest"]?.first?.hooks.first?.command)
    let hook = try DeviceGateStream(
      URL(filePath: "/bin/sh"), ["-c", command], environment: bench.environment(["CLAUDE_PLUGIN_ROOT": folder]),
      lifetime: 30)
    try hook.send(try ClaudeHookBench.hookInput())
    try hook.closeInput()
    return hook
  }
}
