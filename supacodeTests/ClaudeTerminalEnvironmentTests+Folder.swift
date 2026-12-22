import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

extension ClaudeTerminalEnvironmentTests {
  @Test func theFolderIsKagesOwnNotTheApps() {
    let own = SupacodePaths.baseDirectory.appending(path: "claude-answers", directoryHint: .notDirectory)
    #expect(ClaudeAnswersPlugin.folder == own.path(percentEncoded: false))
  }

  @Test func theFolderHoldsTheHookOnlyWhileTheSwitchIsOn() throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    let root = folder.root
    try folder.follow(isOn: false)
    #expect(!FileManager.default.fileExists(atPath: root.path(percentEncoded: false)))
    try folder.follow(isOn: true)
    #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode", "hooks/hooks.json"])
    #expect(try Data(contentsOf: root.appending(path: "hooks/hooks.json")) == (try place.template("hooks/hooks.json")))
    #expect(
      try Data(contentsOf: root.appending(path: ".claude-plugin/plugin.json"))
        == (try place.template(".claude-plugin/plugin.json")))
    #expect(
      try FileManager.default.destinationOfSymbolicLink(atPath: root.appending(path: "bin/supacode").path)
        == folder.cli.path(percentEncoded: false))
    try folder.follow(isOn: false)
    #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode"])
    try folder.follow(isOn: true)
    #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode", "hooks/hooks.json"])
  }

  @Test func theTestHostNeverWritesKagesFolder() {
    #expect(
      !ClaudeAnswersFolderSync.shouldRun(environment: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]))
    #expect(ClaudeAnswersFolderSync.shouldRun(environment: [:]))
  }
}

nonisolated struct TemporaryPlace {
  let url = URL(filePath: "/tmp/ca-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

  init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

  static var template: URL {
    get throws { try #require(Bundle.main.resourceURL).appending(path: "ClaudeAnswers", directoryHint: .isDirectory) }
  }

  func folder(cli: URL? = nil) throws -> ClaudeAnswersFolder {
    ClaudeAnswersFolder(
      root: url.appending(path: "home/.kage/claude-answers", directoryHint: .isDirectory),
      template: try Self.template,
      cli: try cli ?? #require(Bundle.main.resourceURL).appending(path: "bin/supacode"))
  }

  func template(_ name: String) throws -> Data { try Data(contentsOf: try Self.template.appending(path: name)) }

  func names() throws -> [String] {
    let root = url.appending(path: "home/.kage/claude-answers").path(percentEncoded: false)
    return try FileManager.default.subpathsOfDirectory(atPath: root)
      .filter { $0.hasSuffix(".json") || $0.hasPrefix("bin/") }.sorted()
  }

  func remove() { try? FileManager.default.removeItem(at: url) }
}
