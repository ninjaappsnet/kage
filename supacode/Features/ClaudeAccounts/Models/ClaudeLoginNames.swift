import Foundation
import Sharing
import SupacodeSettingsShared

/// The names of Claude logins, stored in `~/.config/kage/claude-logins.json`. A name belongs to the login, not to the
/// folder that holds it; the folders' names in `claude-accounts.json` follow this file.
nonisolated struct ClaudeLoginNames: Codable, Equatable, Sendable {
  struct Entry: Codable, Equatable, Sendable {
    var name: String
    var isNamed = true
    /// The names its folders had before, when they differed.
    var offered: [String] = []
  }

  /// A folder, its name so far and the login found in it.
  struct Folder: Equatable, Sendable {
    var accountID: ClaudeAccountID
    var name: String
    var login: ClaudeLoginFingerprint
  }

  /// The random value of this Mac that fingerprints are made with.
  var key: Data?
  var logins: [ClaudeLoginFingerprint: Entry] = [:]
  /// The login each folder held last.
  var folders: [ClaudeAccountID: ClaudeLoginFingerprint] = [:]

  /// Takes down which folder holds which login. A login without a name takes that of the folder it is first found in.
  mutating func take(_ seen: [Folder]) {
    let new = seen.filter { folders[$0.accountID] == nil && !Self.isPlaceholder($0.name) }
    for folder in seen {
      folders[folder.accountID] = folder.login
      guard logins[folder.login]?.isNamed != true else { continue }
      let names = new.filter { $0.login == folder.login }.map(\.name).reduce(into: [String]()) { names, name in
        if !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { names.append(name) }
      }
      if names.count == 1 {
        logins[folder.login] = Entry(name: names[0])
      } else if logins[folder.login] == nil {
        logins[folder.login] = Entry(name: freePlaceholder(), isNamed: false, offered: names)
      }
    }
  }

  func entry(of accountID: ClaudeAccountID) -> Entry? {
    folders[accountID].flatMap { logins[$0] }
  }

  /// False when no login was found in the folder yet.
  mutating func rename(loginIn accountID: ClaudeAccountID, to name: String) -> Bool {
    guard let login = folders[accountID] else { return false }
    logins[login] = Entry(name: name)
    return true
  }

  private static let placeholder = "Unnamed login"

  private static func isPlaceholder(_ name: String) -> Bool {
    name == placeholder || name.hasPrefix("\(placeholder) ")
  }

  private func freePlaceholder() -> String {
    let taken = Set(logins.values.map(\.name))
    var name = Self.placeholder
    var number = 2
    while taken.contains(name) {
      name = "\(Self.placeholder) \(number)"
      number += 1
    }
    return name
  }
}

nonisolated extension SupacodePaths {
  static var claudeLoginsFileURL: URL {
    configBaseDirectory.appending(path: "claude-logins.json", directoryHint: .notDirectory)
  }
}

nonisolated struct ClaudeLoginNamesKey: SharedKey {
  private static let logger = SupaLogger("ClaudeAccounts")

  private let file = ClaudePrivateFile(url: SupacodePaths.claudeLoginsFileURL, empty: ClaudeLoginNames())

  var id: URL { file.url }

  func load(context _: LoadContext<ClaudeLoginNames>, continuation: LoadContinuation<ClaudeLoginNames>) {
    do {
      guard let names = try file.load() else { return continuation.resumeReturningInitialValue() }
      continuation.resume(returning: names)
    } catch {
      Self.logger.error("claude-logins.json can't be read; the logins take their folders' names.")
      continuation.resumeReturningInitialValue()
    }
  }

  func subscribe(
    context _: LoadContext<ClaudeLoginNames>,
    subscriber _: SharedSubscriber<ClaudeLoginNames>
  ) -> SharedSubscription {
    SharedSubscription {}
  }

  func save(_ value: ClaudeLoginNames, context _: SaveContext, continuation: SaveContinuation) {
    continuation.resume(with: Result { try file.save(value) })
  }
}

nonisolated extension SharedReaderKey where Self == ClaudeLoginNamesKey.Default {
  static var claudeLoginNames: Self {
    Self[ClaudeLoginNamesKey(), default: ClaudeLoginNames()]
  }
}
