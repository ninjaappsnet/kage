import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct ClaudeLoginReminderTests {
  private let work = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/kage-claude/work")
  private let now = LockIsolated(Date(timeIntervalSince1970: 1_000_000))
  private let sent = LockIsolated<[String]>([])

  private nonisolated static let halfHour: TimeInterval = 30 * 60
  private nonisolated static let hour: TimeInterval = 60 * 60
  private nonisolated static let day: TimeInterval = 24 * 60 * 60

  private var loggedIn: ClaudeAuthStatus { ClaudeAuthStatus(loggedIn: true) }
  private var loggedOut: ClaudeAuthStatus { ClaudeAuthStatus(loggedIn: false) }
  private var expired: ClaudeAuthStatus {
    ClaudeAuthStatus(loggedIn: true, loginExpiresAt: Date(timeIntervalSince1970: 0))
  }

  private func savedFile(known: Bool = true) -> ClaudeAccountsFile {
    var file = ClaudeAccountsFile()
    file.accounts = [work]
    file.loggedInAccountIDs = known ? [work.id] : []
    return file
  }

  private func store(with file: ClaudeAccountsFile) -> TestStoreOf<ClaudeAccountsFeature> {
    let state = ClaudeAccountsFeature.State()
    state.$file.withLock { $0 = file }
    let store = TestStore(initialState: state) {
      ClaudeAccountsFeature()
    } withDependencies: { [now, sent] in
      $0.date = DateGenerator { now.value }
      $0[SystemNotificationClient.self].send = { _, body, _ in sent.withValue { $0.append(body) } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  @discardableResult
  private func read(
    _ status: ClaudeAuthStatus,
    after pause: TimeInterval = 0,
    in store: TestStoreOf<ClaudeAccountsFeature>
  ) async -> Int {
    now.withValue { $0.addTimeInterval(pause) }
    await store.send(.statusLoaded(work.id, .success(status))).finish()
    await store.skipReceivedActions(strict: false)
    return sent.value.count
  }

  private func restarted(_ store: TestStoreOf<ClaudeAccountsFeature>) throws -> TestStoreOf<ClaudeAccountsFeature> {
    let saved = try JSONEncoder().encode(store.state.file)
    return self.store(with: try JSONDecoder().decode(ClaudeAccountsFile.self, from: saved))
  }

  @Test(.dependencies) func aLogoutIsRemindedOfOnceAlsoDaysLaterAndAfterARestart() async throws {
    let first = store(with: savedFile())

    #expect(await read(loggedOut, in: first) == 1)
    #expect(await read(loggedOut, after: Self.halfHour, in: first) == 1)
    #expect(await read(loggedOut, after: 2 * Self.day, in: first) == 1)
    #expect(await read(loggedOut, after: 2 * Self.day, in: try restarted(first)) == 1)
  }

  @Test(.dependencies) func anExpiredLoginIsRemindedOfOnceAlsoDaysLater() async {
    let store = store(with: savedFile())

    #expect(await read(expired, in: store) == 1)
    #expect(await read(expired, after: Self.halfHour, in: store) == 1)
    #expect(await read(expired, after: 2 * Self.day, in: store) == 1)
  }

  @Test(.dependencies) func anExpiredLoginThatThenReadsAsLoggedOutIsTheSameEnd() async {
    let store = store(with: savedFile())

    #expect(await read(expired, in: store) == 1)
    #expect(await read(loggedOut, after: 2 * Self.day, in: store) == 1)
  }

  @Test(.dependencies) func aLogoutAfterALaterLoginIsRemindedOfAgain() async {
    let store = store(with: savedFile())

    #expect(await read(loggedOut, in: store) == 1)
    #expect(await read(loggedIn, after: Self.day, in: store) == 1)
    #expect(await read(loggedOut, after: Self.halfHour, in: store) == 2)
  }

  @Test(.dependencies) func aSecondEndWithinTheDayIsToldOnceAfterIt() async {
    let store = store(with: savedFile())

    #expect(await read(loggedOut, in: store) == 1)
    #expect(await read(loggedIn, after: Self.hour, in: store) == 1)
    #expect(await read(loggedOut, after: Self.hour, in: store) == 1)
    #expect(await read(loggedOut, after: Self.day, in: store) == 2)
    #expect(await read(loggedOut, after: 2 * Self.day, in: store) == 2)
  }

  @Test(.dependencies) func anEndHeldByTheDayIsNotToldWhenTheAccountIsLoggedInByThen() async {
    let store = store(with: savedFile())

    #expect(await read(loggedOut, in: store) == 1)
    #expect(await read(loggedIn, after: Self.hour, in: store) == 1)
    #expect(await read(loggedOut, after: Self.hour, in: store) == 1)
    #expect(await read(loggedIn, after: Self.day, in: store) == 1)
  }

  @Test(.dependencies) func aFailedReadBetweenTwoLoggedOutOnesChangesNothing() async {
    let store = store(with: savedFile())

    #expect(await read(loggedOut, in: store) == 1)
    now.withValue { $0.addTimeInterval(2 * Self.day) }
    await store.send(.statusLoaded(work.id, .failure(ClaudeAccountsError.claudeNotFound))).finish()
    #expect(await read(loggedOut, after: Self.halfHour, in: store) == 1)
  }

  @Test(.dependencies) func theWarningBeforeAnEndComesAtMostOnceADay() async {
    let store = store(with: savedFile(known: false))
    let endingLater = ClaudeAuthStatus(loggedIn: true, loginExpiresAt: now.value.addingTimeInterval(3 * Self.day))

    #expect(await read(endingLater, in: store) == 1)
    #expect(await read(endingLater, after: Self.halfHour, in: store) == 1)
    #expect(await read(endingLater, after: Self.day, in: store) == 2)
  }

  @Test(.dependencies) func anEndAfterAWarningIsToldADayAfterTheWarning() async {
    let store = store(with: savedFile(known: false))
    let endingSoon = ClaudeAuthStatus(loggedIn: true, loginExpiresAt: now.value.addingTimeInterval(Self.hour))

    #expect(await read(endingSoon, in: store) == 1)
    #expect(await read(endingSoon, after: 2 * Self.hour, in: store) == 1)
    #expect(await read(endingSoon, after: Self.day, in: store) == 2)
    #expect(await read(endingSoon, after: 2 * Self.day, in: store) == 2)
    #expect(sent.value.last?.contains("has expired") == true)
  }

  @Test(.dependencies) func anEndedAccountSavedByAnEarlierKageIsRemindedOfOnce() async throws {
    let saved = """
      {
        "accounts": [{"id": "work", "name": "Work", "configDirectoryPath": "/tmp/kage-claude/work"}],
        "loggedInAccountIDs": ["work"],
        "lastReminderAt": {}
      }
      """
    let store = store(with: try JSONDecoder().decode(ClaudeAccountsFile.self, from: Data(saved.utf8)))

    #expect(await read(expired, in: store) == 1)
    #expect(await read(expired, after: 2 * Self.day, in: store) == 1)
    #expect(await read(loggedOut, after: 2 * Self.day, in: store) == 1)
  }

  @Test(.dependencies) func theSavedFileGetsNoNewField() async throws {
    let store = store(with: savedFile())
    await read(loggedOut, in: store)

    let saved = try JSONEncoder().encode(store.state.file)
    let fields = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any]).keys

    #expect(
      Set(fields).isSubset(of: [
        "accounts", "mainAccountName", "defaultAccountID", "repositoryAccountIDs", "tabAccountIDs",
        "mcpServersBaseline", "loggedInAccountIDs", "lastReminderAt",
      ]))
  }
}
