import Foundation
import Sharing

nonisolated extension SharedKey where Self == AppStorageKey<Bool>.Default {
  /// Settings → iPhone & iPad → Answer Claude from your devices.
  static var answersClaudeFromDevices: Self { Self[.appStorage("answersClaudeFromDevices"), default: false] }
}

/// The plugin folder that gives Claude Code Kage's hook. New terminals name it in an environment variable, so no
/// settings file of Claude Code is ever written.
nonisolated enum ClaudeAnswersPlugin {
  static let variable = "CLAUDE_CODE_PLUGIN_DIRS"

  static var folder: String? {
    Bundle.main.resourceURL?.appending(path: "ClaudeAnswers", directoryHint: .notDirectory).path(percentEncoded: false)
  }

  static func variables(isLocal: Bool, over environment: [String: String]) -> [String: String] {
    @Shared(.answersClaudeFromDevices) var isOn
    return variables(
      isOn: isOn, isLocal: isLocal, folder: folder,
      alreadySet: environment[variable] ?? ProcessInfo.processInfo.environment[variable])
  }

  static func variables(isOn: Bool, isLocal: Bool, folder: String?, alreadySet: String?) -> [String: String] {
    guard isOn, isLocal, let folder, !folder.contains(":") else { return [:] }
    let set = (alreadySet ?? "").split(separator: ":").map(String.init)
    return [variable: (set.contains(folder) ? set : set + [folder]).joined(separator: ":")]
  }
}

nonisolated extension [String: String] {
  /// This environment of a new terminal, with Kage's plugin folder while the switch is on.
  func withClaudeAnswers(in worktree: Worktree?) -> Self {
    let added = ClaudeAnswersPlugin.variables(isLocal: worktree?.localWorkingDirectory != nil, over: self)
    return merging(added) { _, added in added }
  }
}
