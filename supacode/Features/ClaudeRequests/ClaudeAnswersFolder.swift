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

  func follow(
    isOn: Bool, allowsCommands: Bool = false, allowsChanges: Bool = false, sendsPlansBack: Bool = false
  ) throws {
    let hooks = root.appending(path: "hooks", directoryHint: .isDirectory)
    guard isOn || allowsCommands || allowsChanges || sendsPlansBack else {
      if FileManager.default.fileExists(atPath: hooks.path(percentEncoded: false)) {
        try FileManager.default.removeItem(at: hooks)
      }
      return
    }
    try place(".claude-plugin/plugin.json")
    try linkTheCommand()
    try place("hooks/hooks.json") { questions in
      guard allowsCommands || allowsChanges || sendsPlansBack else { return questions }
      let kinds = [
        (isOn, ClaudeRequestKind.question), (allowsCommands, .command), (allowsChanges, .change),
        (sendsPlansBack, .plan),
      ]
      return try Self.hooks(questions, for: kinds.filter(\.0).map(\.1))
    }
  }

  private nonisolated enum Problem: Error { case unknownTemplate }

  /// The template's entry for questions, once for each kind whose switch is on.
  private static func hooks(_ template: Data, for kinds: [ClaudeRequestKind]) throws -> Data {
    guard var file = try JSONSerialization.jsonObject(with: template) as? [String: Any],
      var hooks = file["hooks"] as? [String: Any], let entries = hooks["PermissionRequest"] as? [[String: Any]],
      entries.count == 1
    else { throw Problem.unknownTemplate }
    hooks["PermissionRequest"] = kinds.flatMap(\.hookedTools).map { entries[0].merging(["matcher": $0]) { $1 } }
    file["hooks"] = hooks
    return try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
  }

  private func place(_ name: String, _ change: (Data) throws -> Data = { $0 }) throws {
    let target = root.appending(path: name, directoryHint: .notDirectory)
    let content = try change(Data(contentsOf: template.appending(path: name, directoryHint: .notDirectory)))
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
    following = followTheSwitches(in: folder)
  }

  static func followTheSwitches(in folder: ClaudeAnswersFolder) -> AnyCancellable {
    @Shared(.answersClaudeFromDevices) var isOn
    @Shared(.allowsClaudesCommandsFromDevices) var allowsCommands
    @Shared(.allowsClaudesChangesFromDevices) var allowsChanges
    @Shared(.sendsClaudesPlansBackFromDevices) var sendsPlansBack
    let (answers, commands, changes, plans) = ($isOn, $allowsCommands, $allowsChanges, $sendsPlansBack)
    let follow = {
      do {
        try folder.follow(
          isOn: answers.wrappedValue, allowsCommands: commands.wrappedValue, allowsChanges: changes.wrappedValue,
          sendsPlansBack: plans.wrappedValue)
      } catch {
        logger.warning("Kage's plugin folder for Claude Code couldn't follow the switch: \(error.localizedDescription)")
      }
    }
    follow()
    return $isOn.publisher
      .merge(with: $allowsCommands.publisher, $allowsChanges.publisher, $sendsPlansBack.publisher)
      .receive(on: DispatchQueue.main)
      .sink { _ in MainActor.assumeIsolated { follow() } }
  }
}
