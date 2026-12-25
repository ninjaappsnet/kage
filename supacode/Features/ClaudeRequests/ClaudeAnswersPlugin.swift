import Foundation
import Sharing
import SupacodeSettingsShared

nonisolated extension SharedKey where Self == AppStorageKey<Bool>.Default {
  static var answersClaudeFromDevices: Self { Self[.appStorage("answersClaudeFromDevices"), default: false] }

  static var allowsClaudesCommandsFromDevices: Self {
    Self[.appStorage("allowsClaudesCommandsFromDevices"), default: false]
  }

  static var allowsClaudesChangesFromDevices: Self {
    Self[.appStorage("allowsClaudesChangesFromDevices"), default: false]
  }

  static var sendsClaudesPlansBackFromDevices: Self {
    Self[.appStorage("sendsClaudesPlansBackFromDevices"), default: false]
  }
}

nonisolated enum ClaudeAnswersPlugin {
  static let variable = "CLAUDE_CODE_PLUGIN_DIRS"

  static var folder: String {
    SupacodePaths.baseDirectory.appending(path: "claude-answers", directoryHint: .notDirectory)
      .path(percentEncoded: false)
  }

  static func variables(isLocal: Bool, over environment: [String: String]) -> [String: String] {
    @Shared(.answersClaudeFromDevices) var isOn
    @Shared(.allowsClaudesCommandsFromDevices) var allowsCommands
    @Shared(.allowsClaudesChangesFromDevices) var allowsChanges
    @Shared(.sendsClaudesPlansBackFromDevices) var sendsPlansBack
    return variables(
      isOn: isOn || allowsCommands || allowsChanges || sendsPlansBack, isLocal: isLocal, folder: folder,
      alreadySet: environment[variable] ?? ProcessInfo.processInfo.environment[variable])
  }

  static func variables(isOn: Bool, isLocal: Bool, folder: String?, alreadySet: String?) -> [String: String] {
    guard isOn, isLocal, let folder, !folder.contains(":") else { return [:] }
    let set = (alreadySet ?? "").split(separator: ":").map(String.init)
    return [variable: (set.contains(folder) ? set : set + [folder]).joined(separator: ":")]
  }
}

nonisolated extension [String: String] {
  func withClaudeAnswers(in worktree: Worktree?) -> Self {
    let added = ClaudeAnswersPlugin.variables(isLocal: worktree?.localWorkingDirectory != nil, over: self)
    return merging(added) { _, added in added }
  }
}
