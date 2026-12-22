import Combine
import Foundation
import Sharing
import SupacodeSettingsShared

nonisolated struct ClaudeAnswersFolder: Sendable {
  var root: URL
  var template: URL
  var cli: URL

  static var live: Self? {
    guard let resources = Bundle.main.resourceURL else { return nil }
    return Self(
      root: URL(filePath: ClaudeAnswersPlugin.folder, directoryHint: .isDirectory),
      template: resources.appending(path: "ClaudeAnswers", directoryHint: .isDirectory),
      cli: resources.appending(path: "bin/supacode", directoryHint: .notDirectory))
  }

  func follow(isOn: Bool) throws {
    let hooks = root.appending(path: "hooks", directoryHint: .isDirectory)
    guard isOn else {
      if FileManager.default.fileExists(atPath: hooks.path(percentEncoded: false)) {
        try FileManager.default.removeItem(at: hooks)
      }
      return
    }
    try place(".claude-plugin/plugin.json")
    try linkTheCommand()
    try place("hooks/hooks.json")
  }

  private func place(_ name: String) throws {
    let target = root.appending(path: name, directoryHint: .notDirectory)
    let content = try Data(contentsOf: template.appending(path: name, directoryHint: .notDirectory))
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try content.write(to: target, options: .atomic)
  }

  private func linkTheCommand() throws {
    let link = root.appending(path: "bin/supacode", directoryHint: .notDirectory)
    let path = link.path(percentEncoded: false)
    let destination = cli.path(percentEncoded: false)
    try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    switch try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
    case destination: return
    case nil where !FileManager.default.fileExists(atPath: path): break
    default: try FileManager.default.removeItem(atPath: path)
    }
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)
  }
}

@MainActor
enum ClaudeAnswersFolderSync {
  nonisolated static let testHostVariable = "XCTestConfigurationFilePath"
  private static let logger = SupaLogger("ClaudeAnswers")
  private static var following: AnyCancellable?

  nonisolated static func shouldRun(environment: [String: String]) -> Bool { environment[testHostVariable] == nil }

  static func run() {
    guard shouldRun(environment: ProcessInfo.processInfo.environment), let folder = ClaudeAnswersFolder.live else {
      return
    }
    @Shared(.answersClaudeFromDevices) var isOn
    follow(isOn, in: folder)
    following = $isOn.publisher.receive(on: DispatchQueue.main).sink { isOn in
      MainActor.assumeIsolated { follow(isOn, in: folder) }
    }
  }

  private static func follow(_ isOn: Bool, in folder: ClaudeAnswersFolder) {
    do {
      try folder.follow(isOn: isOn)
    } catch {
      logger.warning("Kage's plugin folder for Claude Code couldn't follow the switch: \(error.localizedDescription)")
    }
  }
}
