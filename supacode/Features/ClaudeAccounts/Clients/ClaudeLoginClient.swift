import ComposableArchitecture
import Foundation

/// Looks at which login an account's config folder holds.
nonisolated struct ClaudeLoginClient: Sendable {
  var stamp: @Sendable (ClaudeAccount) -> ClaudeLoginStamp?
  var login: @Sendable (ClaudeAccount, _ key: Data) -> ClaudeLogin?

  static func live(homeDirectory: URL) -> Self {
    Self(
      stamp: { ClaudeLoginStamp.read($0.globalStateURL(homeDirectory: homeDirectory)) },
      login: { ClaudeLogin.read(globalStateURL: $0.globalStateURL(homeDirectory: homeDirectory), key: $1) }
    )
  }
}

nonisolated extension ClaudeLoginClient: DependencyKey {
  static let liveValue = live(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)

  static let testValue = Self(
    stamp: unimplemented("ClaudeLoginClient.stamp", placeholder: nil),
    login: unimplemented("ClaudeLoginClient.login", placeholder: nil)
  )
}
