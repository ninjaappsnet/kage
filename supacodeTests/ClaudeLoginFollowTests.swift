import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct ClaudeLoginFollowTests {
  private typealias Feature = ClaudeAccountsFeature

  private let clock = TestClock()
  private let logins: MadeUpLogins
  private let asked = LockIsolated<[String]>([])
  private let notified = LockIsolated<[String]>([])

  init() {
    logins = MadeUpLogins(["main": "anna", "work": "ben"])
  }

  private func state(_ configure: (inout ClaudeAccountsFile) -> Void = { _ in }) -> Feature.State {
    let state = Feature.State()
    state.$file.withLock { file in
      file = ClaudeAccountsFile()
      file.mainAccountName = "Anna"
      file.accounts = [ClaudeAccount(id: "work", name: "Ben", configDirectoryPath: "/made-up/work")]
      configure(&file)
    }
    return state
  }

  private func store(
    _ state: Feature.State, status: (@Sendable (ClaudeAccount) async throws -> ClaudeAuthStatus)? = nil
  ) -> TestStoreOf<Feature> {
    let start = clock.now
    let store = TestStore(initialState: state) {
      Feature()
    } withDependencies: { [clock, logins, asked, notified] in
      $0.continuousClock = clock
      $0.date = DateGenerator {
        Date(timeIntervalSince1970: 1_000_000 + TimeInterval(start.duration(to: clock.now).components.seconds))
      }
      $0[ClaudeLoginClient.self] = logins.client
      $0[SystemNotificationClient.self].send = { _, body, _ in notified.withValue { $0.append(body) } }
      $0[ClaudeAccountsClient.self].authStatus = { account in
        let person = logins.person(in: account.id) ?? "nobody"
        asked.withValue { $0.append("status \(account.id) \(person)") }
        return try await status?(account) ?? ClaudeAuthStatus(loggedIn: true, email: "\(person)@example.com")
      }
      $0[ClaudeAccountsClient.self].usage = { account in
        asked.withValue { $0.append("usage \(account.id) \(logins.person(in: account.id) ?? "nobody")") }
        return ClaudeUsage(fiveHour: nil, sevenDay: .init(percentUsed: 42, resetsAt: nil))
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  private func launched(_ store: TestStoreOf<Feature>) async {
    await store.send(.task)
    await store.receive(\.logins.seen)
    await store.receive(\.usageLoaded)
    await store.receive(\.usageLoaded)
    asked.setValue([])
  }

  private func look(_ store: TestStoreOf<Feature>) async {
    await clock.advance(by: Feature.loginLookInterval)
    await store.receive(\.logins.look)
    await store.receive(\.logins.seen)
  }

  @Test(.dependencies) func aSwapShowsTheNewNameAtTheNextLookAndAsksAnew() async {
    let store = store(state())
    await launched(store)
    #expect(store.state.file.allAccounts.map(\.name) == ["Anna", "Ben"])

    logins.put("cleo", in: "work")
    await look(store)
    #expect(store.state.file.allAccounts.map(\.name) == ["Anna", "Unnamed login"])
    #expect(store.state.statuses["work"] == .loading)
    #expect(store.state.usages["work"] == nil)
    #expect(store.state.usages["main"] != nil)

    await store.send(.refreshStatuses)
    await store.receive(\.statusLoaded)
    await store.send(.refreshUsage("work"))
    #expect(asked.value.allSatisfy { $0.contains("main") })

    asked.setValue([])
    await clock.advance(by: Feature.loginSettlingTime)
    await store.receive(\.logins.askAgain)
    await store.receive(\.usageLoaded)
    #expect(asked.value == ["status work cleo", "usage work cleo"])
    #expect(store.state.statuses["work"] == .loaded(ClaudeAuthStatus(loggedIn: true, email: "cleo@example.com")))

    asked.setValue([])
    await clock.advance(by: Feature.loginSecondQuestionDelay)
    await store.receive(\.logins.askAgain)
    await store.receive(\.usageLoaded)
    #expect(asked.value == ["status work cleo", "usage work cleo"])

    logins.put("ben", in: "work")
    await look(store)
    #expect(store.state.file.allAccounts.map(\.name) == ["Anna", "Ben"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func anAnswerAboutAnotherLoginIsDropped() async {
    let (answers, answer) = AsyncStream<Void>.makeStream()
    let store = store(state { $0.loggedInAccountIDs = ["work"] }) { account in
      guard account.id == "work" else { return ClaudeAuthStatus(loggedIn: true) }
      for await _ in answers { break }
      return ClaudeAuthStatus(loggedIn: false)
    }
    await store.send(.task)
    await store.receive(\.logins.seen)
    await store.receive(\.usageLoaded)

    logins.put("cleo", in: "work")
    answer.yield()
    await store.receive(\.logins.seen)
    #expect(store.state.file.account(id: "work")?.name == "Unnamed login")
    #expect(store.state.statuses["work"] == .loading)
    #expect(notified.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aFileThatNamesNobodyChangesNothing() async {
    let store = store(state())
    await launched(store)

    logins.put(nil, in: "work")
    await look(store)
    #expect(store.state.file.account(id: "work")?.name == "Ben")
    #expect(store.state.statuses["work"] != .loading)

    logins.put("ben", in: "work")
    await look(store)
    #expect(store.state.file.account(id: "work")?.name == "Ben")
    #expect(asked.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aFileIsReadOnlyWhenItChanged() async {
    let store = store(state())
    await launched(store)
    let reads = logins.reads

    await clock.advance(by: Feature.loginLookInterval)
    await store.receive(\.logins.look)

    logins.put("anna", in: "main")
    await look(store)
    #expect(logins.reads == reads + 1)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aSwapWhileKageWasClosedIsSeenAtLaunch() async {
    let state = state()
    state.$loginNames.withLock {
      $0 = ClaudeLoginNames(
        key: Data("made-up key".utf8), logins: ["anna": .init(name: "Anna"), "ben": .init(name: "Ben")],
        folders: ["main": "anna", "work": "ben"])
    }
    logins.put("anna", in: "work")
    let store = store(state)
    await store.send(.task)
    await store.receive(\.logins.seen)
    #expect(store.state.file.account(id: "work")?.name == "Anna")
    #expect(store.state.settlingAccountIDs == ["work"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aLoginWithTwoNamesIsNamedOnceForAllItsFolders() async {
    logins.put("anna", in: "work")
    let store = store(state())
    await launched(store)
    #expect(store.state.file.allAccounts.map(\.name) == ["Unnamed login", "Unnamed login"])
    let unnamed = ClaudeUnnamedLogin(email: "anna@example.com", organisation: "Example", offered: ["Anna", "Ben"])
    #expect(store.state.unnamedLogin(in: "work") == unnamed)
    #expect(store.state.nameOnThisMac(of: store.state.file.mainAccount) == "Unnamed login (anna@example.com)")

    await store.send(.renameAccount("work", "Unnamed login"))
    #expect(store.state.unnamedLogin(in: "work") == unnamed)
    await store.send(.renameAccount("work", "Ben"))
    #expect(store.state.file.allAccounts.map(\.name) == ["Ben", "Ben"])
    #expect(store.state.unnamedLogin(in: "main") == nil)
    #expect(store.state.nameOnThisMac(of: store.state.file.mainAccount) == "Ben")
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func withOnlyTheMainAccountNothingIsLookedAt() async {
    let store = store(state { $0.accounts = [] })
    await store.send(.task)
    await store.receive(\.usageLoaded)
    await clock.advance(by: Feature.loginLookInterval)
    await store.receive(\.logins.look)
    #expect(logins.reads == 0)
    #expect(store.state.loginNames == ClaudeLoginNames())
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func removingTheLastAccountForgetsTheLogins() async {
    let store = store(state())
    await launched(store)
    #expect(!store.state.loginNames.logins.isEmpty)
    await store.send(.alert(.presented(.confirmRemove("work"))))
    #expect(store.state.loginNames == ClaudeLoginNames())
    #expect(store.state.loginLooks.isEmpty)
    #expect(store.state.file.mainAccount.name == "Anna")
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func theTagAndTheSnapshotFollowTheLogin() async {
    let store = store(state())
    await launched(store)
    let tab = UUID()
    logins.put("cleo", in: "work")
    await look(store)
    #expect(
      ClaudeAccountTabTag.label(contentID: tab, file: store.state.file, accountIDs: [tab: "work"]) == "Unnamed login")
    let reported = HostSnapshotBuilder.claudeAccounts(file: store.state.file, usages: store.state.usages)
    #expect(reported.map(\.name) == ["Anna", "Unnamed login"])
    #expect(reported.last?.menuTitle == "Unnamed login")
    await store.skipInFlightEffects(strict: false)
  }

  @Test func theTooltipsSayWhoTheTabIsLoggedInAs() {
    #expect(ClaudeAccountTabTag.help(name: "Ben") == "This tab's Claude account is logged in as Ben")
    let account = ClaudeAccount(id: "work", name: "Unnamed login", configDirectoryPath: "/made-up/work")
    let line = ClaudeUsageSidebarPanel.accountLines(
      accounts: [account], statuses: [:], usages: [:], usageFailures: [:],
      nameOnThisMac: { "\($0.name) (cleo@example.com)" }, logIn: { _ in }
    ).first
    #expect(line?.help == "Unnamed login (cleo@example.com): Checking…")
    #expect(line?.account.name == "Unnamed login")
  }
}
