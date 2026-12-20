import Darwin
import Foundation

/// Where nothing opens for a paired device outside the projects, whatever Claude names. Everything else does.
nonisolated struct DeviceNamedPlaces: Equatable, Sendable {
  private static let scratchpad = "scratchpad"

  var homes: [String]
  /// Closed with everything below them.
  var closed: [String] = []
  /// Where Kage keeps worktrees, as <folder>/<repository>/<worktree>.
  var worktreeFolders: [String] = []
  /// Claude's, of which only the scratchpads open.
  var temporaryFolders: [String] = []

  /// Takes the real place of what was opened, never a path as somebody wrote it.
  func isOpen(_ place: String) -> Bool {
    guard let place = DevicePlace(place), !place.isClosedByItself, !place.isInConversations else { return false }
    let homes = homes.compactMap(DevicePlace.init)
    if homes.contains(where: { $0.isAtOrBelow(place) }) { return false }
    if closed.compactMap(DevicePlace.init).contains(where: place.isAtOrBelow) { return false }
    let temporary = temporaryFolders.compactMap(DevicePlace.init).filter(place.isAtOrBelow)
    if !temporary.isEmpty { return temporary.allSatisfy { place.names(below: $0).contains(Self.scratchpad) } }
    if worktreeFolders.compactMap(DevicePlace.init).contains(where: place.isInAWorktree) { return true }
    return !homes.contains(where: place.isHidden)
  }
}

nonisolated struct DevicePlace: Equatable, Sendable {
  private static let dataVolume = ["system", "volumes", "data"]

  private(set) var names: [String]
  private(set) var folded: [String]

  init?(_ path: String) {
    guard path.utf8.first == UInt8(ascii: "/") else { return nil }
    names = Self.names(in: path)
    guard !names.contains("."), !names.contains("..") else { return nil }
    folded = names.map { $0.folding(options: .caseInsensitive, locale: nil) }
    if folded.starts(with: Self.dataVolume) {
      names.removeFirst(Self.dataVolume.count)
      folded.removeFirst(Self.dataVolume.count)
    }
  }

  /// A slash followed by a combining accent is one Character, but still a slash to the file system.
  static func names(in path: String) -> [String] {
    path.utf8.split(separator: UInt8(ascii: "/")).map { String(Substring($0)) }
  }

  var isClosedByItself: Bool {
    switch folded.count {
    case 0, 1: true
    case 2: ["private", "users", "volumes"].contains(folded[0])
    case 3: folded.starts(with: ["private", "var"])
    case 4...6: folded.starts(with: ["private", "var", "folders"])
    default: false
    }
  }

  /// Claude's conversations, also those of a copy or a backup and of another user.
  var isInConversations: Bool {
    folded.indices.contains { index in
      let path = folded[index...]
      return path.starts(with: [".claude", "projects"])
        || path.first == "claude-accounts" && path.dropFirst(2).first == "projects"
    }
  }

  func isAtOrBelow(_ other: DevicePlace) -> Bool { folded.starts(with: other.folded) }

  func names(below other: DevicePlace) -> ArraySlice<String> { names.dropFirst(other.names.count) }

  func isInAWorktree(of folder: DevicePlace) -> Bool {
    names.starts(with: folder.names) && names.count >= folder.names.count + 2
  }

  func isHidden(in home: DevicePlace) -> Bool {
    guard isAtOrBelow(home), folded.count > home.folded.count else { return false }
    let name = folded[home.folded.count]
    return name.utf8.first == UInt8(ascii: ".") || name == "library"
  }
}

nonisolated extension DeviceNamedPlaces {
  static func onThisMac(
    homes: [String], accountFolders: [String], temporaryFolders: [String], user: uid_t = getuid()
  ) -> DeviceNamedPlaces {
    let homes = homes.flatMap(spellings)
    let homePlaces = homes.compactMap(DevicePlace.init)
    let hidden = homes.flatMap { home in
      links(in: home).filter { link in homePlaces.contains { DevicePlace(link)?.isHidden(in: $0) == true } }
    }
    let linked = (hidden + accountFolders.flatMap(links)).compactMap(DeviceOpenFile.realPlace)
    let ownPlaces = linked.filter { target in
      guard let place = DevicePlace(target) else { return false }
      return !homePlaces.contains { $0.isAtOrBelow(place) }
    }
    return DeviceNamedPlaces(
      homes: homes, closed: accountFolders.flatMap(spellings) + ownPlaces,
      worktreeFolders: homes.compactMap { DeviceOpenFile.realPlace($0 + "/.kage/repos") },
      temporaryFolders: (["/private/tmp/claude-\(user)"] + temporaryFolders).flatMap(spellings))
  }

  private static func spellings(of path: String) -> [String] {
    let real = DeviceOpenFile.realPlace(path)
    return [path] + (real == path ? [] : [real].compactMap { $0 })
  }

  private static func links(in folder: String) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return names.map { folder + "/" + $0 }.filter { DeviceOpenFile.isLink($0) }
  }
}

/// The folders Claude Code keeps conversations, logins and temporary files in on this Mac.
nonisolated enum ClaudeFolders {
  private struct Accounts: Decodable {
    struct Account: Decodable { var configDirectoryPath: String? }
    var accounts: [Account]
  }

  static func accounts(home: String, environment: [String: String], running: [ProcessLaunch]) -> [String] {
    let kage = home + "/.kage/claude-accounts"
    let made = ((try? FileManager.default.contentsOfDirectory(atPath: kage)) ?? []).map { kage + "/" + $0 }
    let settings = [home + "/.config", environment["XDG_CONFIG_HOME"]].compactMap { $0 }.flatMap { folder in
      let data = FileManager.default.contents(atPath: folder + "/kage/claude-accounts.json") ?? Data()
      return (try? JSONDecoder().decode(Accounts.self, from: data))?.accounts.compactMap(\.configDirectoryPath) ?? []
    }
    let inUse = ([environment] + running.map(\.environment)).compactMap { $0["CLAUDE_CONFIG_DIR"] }
    return ([home + "/.claude"] + made + settings + inUse).filter { $0.hasPrefix("/") }
  }

  /// Every Claude Code running on this Mac, with the tabs' whose processes Kage's hooks reported.
  static func running(reported: [pid_t]) -> [ProcessLaunch] {
    let own = RunningProcess.all().filter { $0.user == getuid() }.map(\.identity.pid)
    return Set(reported + own).compactMap { pid in
      ProcessLaunch.of(pid).flatMap { reported.contains(pid) || $0.claudeArguments != nil ? $0 : nil }
    }
  }

  static func temporary(of running: [ProcessLaunch], user: uid_t = getuid()) -> [String] {
    running.compactMap { $0.environment["CLAUDE_CODE_TMPDIR"] }.filter { $0.hasPrefix("/") }
      .map { $0 + "/claude-\(user)" }
  }
}
