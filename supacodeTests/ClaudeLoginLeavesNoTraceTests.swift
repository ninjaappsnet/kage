import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// A made-up person logs in to a folder of a made-up home. Nothing that tells who it is reaches a snapshot, a
/// notification, the log or a file but Claude Code's own.
@MainActor
@Suite(.serialized)
struct ClaudeLoginLeavesNoTraceTests {
  private struct Person {
    let account = "kageaccount\(UUID().uuidString.prefix(8))"
    let organisationID = "kageorgid\(UUID().uuidString.prefix(8))"
    let email = "kagemail\(UUID().uuidString.prefix(8))@example.com"
    let organisation = "kageorgname\(UUID().uuidString.prefix(8))"

    var all: [String] { [account, organisationID, email, organisation] }

    func logIn(to file: URL) throws {
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      let state = [
        "oauthAccount": [
          "accountUuid": account, "organizationUuid": organisationID, "emailAddress": email,
          "organizationName": organisation,
        ]
      ]
      try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }
  }

  private nonisolated static func storage(below home: URL) -> ClaudePrivateFileStorage {
    let live = ClaudePrivateFileStorageKey.liveValue
    let config = home.appending(path: ".config/kage", directoryHint: .isDirectory)
    let moved: @Sendable (URL) -> URL = { config.appending(path: $0.lastPathComponent) }
    return ClaudePrivateFileStorage(
      load: { try live.load(moved($0)) },
      save: { try live.save($0, moved($1)) },
      remove: { try live.remove(moved($0)) },
      names: { _ in live.names(config) })
  }

  @Test(.dependencies, .timeLimit(.minutes(2))) func aLoginLeavesNoTrace() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "kage-login-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let work = ClaudeAccount(
      id: "work", name: "Work", configDirectoryPath: home.appending(path: "work").path(percentEncoded: false))
    let (first, second) = (Person(), Person())
    let mainFile = ClaudeAccount.main().globalStateURL(homeDirectory: home)
    try first.logIn(to: mainFile)
    try first.logIn(to: work.globalStateURL(homeDirectory: home))
    let notified = LockIsolated<[String]>([])
    let clock = TestClock()
    let start = Date()

    let written = try await StandardOutput.written {
      try await withDependencies {
        $0.claudePrivateFileStorage = Self.storage(below: home)
      } operation: {
        let state = ClaudeAccountsFeature.State()
        state.$file.withLock { $0.accounts = [work] }
        let store = TestStore(initialState: state) {
          ClaudeAccountsFeature()
        } withDependencies: {
          $0.continuousClock = clock
          $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
          $0[ClaudeLoginClient.self] = .live(homeDirectory: home)
          $0[SystemNotificationClient.self].send = { title, body, _ in
            notified.withValue { $0 += [title, body] }
          }
          $0[ClaudeAccountsClient.self].authStatus = { _ in
            ClaudeAuthStatus(
              loggedIn: true, email: second.email, orgName: second.organisation,
              loginExpiresAt: Date(timeIntervalSince1970: 1_000_060))
          }
          $0[ClaudeAccountsClient.self].usage = { _ in throw ClaudeUsageError.tokenExpired }
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.task)
        await store.receive(\.logins.seen)
        await store.receive(\.accessTokenRenewed)

        try second.logIn(to: work.globalStateURL(homeDirectory: home))
        await clock.advance(by: ClaudeAccountsFeature.loginLookInterval)
        await store.receive(\.logins.seen)
        #expect(store.state.unnamedLogin(in: "work")?.email == second.email)
        await clock.advance(by: ClaudeAccountsFeature.loginSettlingTime)
        await store.receive(\.logins.askAgain)
        await store.receive(\.accessTokenRenewed)

        let json = String(
          bytes: try JSONEncoder().encode(
            HostSnapshotBuilder.claudeAccounts(file: store.state.file, usages: store.state.usages)),
          encoding: .utf8)
        let snapshot = try #require(json)
        #expect(snapshot.contains("Unnamed login 2"))
        SupaLogger("ClaudeAccounts").info("\(String(describing: store.state.loginLooks))")
        for word in first.all + second.all {
          #expect(!snapshot.contains(word))
        }
        await store.skipInFlightEffects(strict: false)
      }
    }

    #expect(notified.value.contains { $0.contains("Unnamed login") })
    let names = home.appending(path: ".config/kage/claude-logins.json").path(percentEncoded: false)
    let mode = try FileManager.default.attributesOfItem(atPath: names)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    let logged = try await OwnLog.messages(since: start)
    for word in first.all + second.all {
      #expect(notified.value.allSatisfy { !$0.contains(word) })
      #expect(!written.contains(word))
      #expect(logged.allSatisfy { !$0.contains(word) })
    }
    let files = CommandLeavesNoTraceTests.files(below: home, holding: first.all + second.all)
    #expect(files.count == 2)
    #expect(files.allSatisfy { $0.hasSuffix("/.claude.json") })
  }
}
