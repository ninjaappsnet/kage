import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import Testing

@testable import supacode

struct ClaudeUsageRemainingTests {
  private let now = Date(timeIntervalSince1970: 1_000_000)

  private func window(resetsIn seconds: TimeInterval?) -> ClaudeUsage.Window {
    ClaudeUsage.Window(percentUsed: 10, resetsAt: seconds.map { now.addingTimeInterval($0) })
  }

  @Test func daysHoursAndMinutes() {
    #expect(window(resetsIn: 2 * 86_400 + 5 * 3_600 + 12 * 60).timeUntilReset(now: now) == "2d 5h 12m")
  }

  @Test func zeroMiddleUnitsAreKept() {
    #expect(window(resetsIn: 86_400 + 7 * 60).timeUntilReset(now: now) == "1d 0h 7m")
  }

  @Test func underADayDropsDays() {
    #expect(window(resetsIn: 5 * 3_600 + 3 * 60).timeUntilReset(now: now) == "5h 3m")
  }

  @Test func underAnHourShowsMinutesOnly() {
    #expect(window(resetsIn: 12 * 60 + 59).timeUntilReset(now: now) == "12m")
  }

  @Test func lastMinute() {
    #expect(window(resetsIn: 30).timeUntilReset(now: now) == "<1m")
  }

  @Test func nothingWithoutAFutureReset() {
    #expect(window(resetsIn: nil).timeUntilReset(now: now) == nil)
    #expect(window(resetsIn: -5).timeUntilReset(now: now) == nil)
  }
}

@MainActor
struct ClaudeUsageSidebarPanelRefreshTests {
  private let work = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/kage-claude/work")
  private let weekly = ClaudeUsage(fiveHour: nil, sevenDay: .init(percentUsed: 42, resetsAt: nil))

  private func state() -> ClaudeAccountsFeature.State {
    var state = ClaudeAccountsFeature.State()
    state.$file.withLock { file in
      file = ClaudeAccountsFile()
      file.accounts = [work]
    }
    state.statuses[ClaudeAccount.mainID] = .loaded(ClaudeAuthStatus(loggedIn: false))
    state.statuses["work"] = .loaded(ClaudeAuthStatus(loggedIn: true))
    return state
  }

  @Test(.dependencies) func visiblePanelRefreshesLoggedInAccountsPeriodically() async {
    let clock = TestClock()
    let fetched = LockIsolated<[ClaudeAccountID]>([])
    let now = LockIsolated(Date(timeIntervalSince1970: 1_000_000))
    let store = TestStore(initialState: state()) {
      ClaudeAccountsFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = DateGenerator { now.value }
      $0[ClaudeAccountsClient.self].usage = { [weekly] account in
        fetched.withValue { $0.append(account.id) }
        return weekly
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.usagePanelAppeared)
    await store.receive(\.usageLoaded)
    #expect(fetched.value == ["work"])

    now.withValue { $0.addTimeInterval(5 * 60) }
    await clock.advance(by: ClaudeAccountsFeature.usagePanelRefreshInterval)
    await store.receive(\.usageLoaded)
    #expect(fetched.value == ["work", "work"])

    await store.send(.usagePanelDisappeared)
    await clock.advance(by: ClaudeAccountsFeature.usagePanelRefreshInterval * 3)
    await store.finish()
    #expect(fetched.value == ["work", "work"])
  }
}

struct SidebarBottomCardAnnouncementTests {
  @Test func featureAnnouncementsAreSuppressed() {
    #expect(SidebarBottomCardView.Slot.layoutModes.withoutAnnouncements == .none)
    #expect(SidebarBottomCardView.Slot.fileExplorerBeta.withoutAnnouncements == .none)
  }

  @Test func actionableCardsStay() {
    #expect(SidebarBottomCardView.Slot.agent(.promptInstall).withoutAnnouncements == .agent(.promptInstall))
    #expect(SidebarBottomCardView.Slot.none.withoutAnnouncements == .none)
  }
}

// MARK: - Why an account shows no usage.

struct ClaudeUsageSidebarPlaceholderTests {
  private let loggedIn = ClaudeAccountsFeature.StatusEntry.loaded(ClaudeAuthStatus(loggedIn: true))

  @Test func anExpiredAccessTokenSaysItIsBeingRenewedInsteadOfAskingForALogin() {
    // The login (refresh token) is still good; Kage has Claude Code renew the
    // short-lived token on every refresh until it works.
    #expect(
      ClaudeUsageSidebarPanel.placeholder(status: loggedIn, usageFailure: .tokenExpired)
        == "Access token expired, renewing…")
    #expect(!ClaudeUsageSidebarPanel.needsLogin(status: loggedIn, usageFailure: .tokenExpired))
  }

  @Test func aLapsedLoginSaysLoggedOutAndOffersALogin() {
    let loggedOut = ClaudeAccountsFeature.StatusEntry.loaded(ClaudeAuthStatus(loggedIn: false))
    #expect(ClaudeUsageSidebarPanel.placeholder(status: loggedOut, usageFailure: nil) == "Logged out")
    #expect(ClaudeUsageSidebarPanel.placeholder(status: loggedIn, usageFailure: .notLoggedIn) == "Logged out")
    #expect(ClaudeUsageSidebarPanel.needsLogin(status: loggedOut, usageFailure: nil))
    #expect(ClaudeUsageSidebarPanel.needsLogin(status: loggedIn, usageFailure: .notLoggedIn))
    #expect(!ClaudeUsageSidebarPanel.needsLogin(status: loggedIn, usageFailure: nil))
    #expect(!ClaudeUsageSidebarPanel.needsLogin(status: nil, usageFailure: nil))
  }

  @Test func otherFailuresNameTheirCause() {
    #expect(
      ClaudeUsageSidebarPanel.placeholder(status: loggedIn, usageFailure: .httpStatus(429))
        == "Usage unavailable (HTTP 429)")
    #expect(ClaudeUsageSidebarPanel.placeholder(status: loggedIn, usageFailure: nil) == "Usage unavailable")
  }

  @Test func theLoginStatusComesFirst() {
    #expect(
      ClaudeUsageSidebarPanel.placeholder(
        status: .loaded(ClaudeAuthStatus(loggedIn: false)), usageFailure: .tokenExpired) == "Logged out")
    #expect(ClaudeUsageSidebarPanel.placeholder(status: .failed("x"), usageFailure: nil) == "Status unavailable")
    #expect(ClaudeUsageSidebarPanel.placeholder(status: nil, usageFailure: nil) == "Checking…")
  }
}

@MainActor
struct ClaudeUsageFailureTests {
  private let work = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/kage-claude/work")
  private let weekly = ClaudeUsage(fiveHour: nil, sevenDay: .init(percentUsed: 42, resetsAt: nil))

  private func state() -> ClaudeAccountsFeature.State {
    let state = ClaudeAccountsFeature.State()
    state.$file.withLock { file in
      file = ClaudeAccountsFile()
      file.accounts = [work]
    }
    return state
  }

  @Test(.dependencies) func aFailedFetchRemembersWhyAndASuccessForgetsIt() async {
    let fails = LockIsolated(true)
    let now = LockIsolated(Date(timeIntervalSince1970: 1_000_000))
    let store = TestStore(initialState: state()) {
      ClaudeAccountsFeature()
    } withDependencies: {
      $0.date = DateGenerator { now.value }
      $0[ClaudeAccountsClient.self].usage = { [weekly] _ in
        if fails.value { throw ClaudeUsageError.tokenExpired }
        return weekly
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.refreshUsage("work"))
    await store.receive(\.usageLoaded)
    #expect(store.state.usageFailures["work"] == .tokenExpired)

    fails.setValue(false)
    now.withValue { $0.addTimeInterval(ClaudeAccountsFeature.usageMinimumInterval + 1) }
    await store.send(.refreshUsage("work"))
    await store.receive(\.usageLoaded)
    #expect(store.state.usageFailures["work"] == nil)
    #expect(store.state.usages["work"]?.usage == weekly)
  }
}

// MARK: - Compact footer line.

struct ClaudeUsageCompactLineTests {
  private let now = Date(timeIntervalSince1970: 1_000_000)

  @Test func theTooltipCarriesTheResetTimeTheLineLeavesOut() throws {
    let weekly = ClaudeUsage.Window(percentUsed: 42, resetsAt: now.addingTimeInterval(2 * 86_400 + 5 * 3_600 + 12 * 60))

    let help = ClaudeUsageSidebarPanel.compactHelp(name: "Work", weekly: weekly, now: now)

    #expect(help.hasPrefix("Work: 42% of the weekly limit used. Resets "))
    #expect(help.hasSuffix(" · 2d 5h 12m left."))
  }

  @Test func withoutAResetTheTooltipIsJustTheUsage() {
    let weekly = ClaudeUsage.Window(percentUsed: 7, resetsAt: nil)

    #expect(
      ClaudeUsageSidebarPanel.compactHelp(name: "Work", weekly: weekly, now: now)
        == "Work: 7% of the weekly limit used.")
  }

  @Test func theBarWarnsNearTheLimit() {
    #expect(ClaudeUsageSidebarPanel.level(percentUsed: 10) == .normal)
    #expect(ClaudeUsageSidebarPanel.level(percentUsed: 75) == .high)
    #expect(ClaudeUsageSidebarPanel.level(percentUsed: 90) == .critical)
  }
}

@MainActor
struct ClaudeUsageLoggedOutWordsTests {
  private typealias Panel = ClaudeUsageSidebarPanel
  private let loggedIn = ClaudeAccountsFeature.StatusEntry.loaded(ClaudeAuthStatus(loggedIn: true))
  private let loggedOut = ClaudeAccountsFeature.StatusEntry.loaded(ClaudeAuthStatus(loggedIn: false))
  private let thisMac = "edrin: Logged out on this Mac. Each Mac has its own Claude login."

  @Test func aLoggedOutLineSaysInItsTooltipThatTheLoginIsThisMacs() {
    #expect(Panel.lineHelp(name: "edrin", status: loggedOut, usageFailure: nil) == thisMac)
    #expect(Panel.lineHelp(name: "edrin", status: loggedIn, usageFailure: .notLoggedIn) == thisMac)
  }

  @Test func theDetailLineSaysLoggedOutOnThisMac() {
    #expect(Panel.detailPlaceholder(status: loggedOut, usageFailure: nil) == "Logged out on this Mac")
    #expect(Panel.detailPlaceholder(status: loggedIn, usageFailure: .notLoggedIn) == "Logged out on this Mac")
    #expect(Panel.detailPlaceholder(status: loggedIn, usageFailure: nil) == "Usage unavailable")
    #expect(Panel.detailPlaceholder(status: .failed("x"), usageFailure: nil) == "Status unavailable")
  }

  @Test func aFailedStatusGivesTheFirstLineOfTheReason() {
    let help = Panel.lineHelp(
      name: "edrin", status: .failed("\n  claude ran into a wall.  \nsecond line"), usageFailure: nil)

    #expect(help == "edrin: Status unavailable. claude ran into a wall.")
  }

  @Test func aLongReasonIsCutTo200Characters() {
    let reason = String(repeating: "a", count: 200) + "bbb"

    let help = Panel.lineHelp(name: "edrin", status: .failed(reason), usageFailure: nil)

    #expect(help == "edrin: Status unavailable. " + String(repeating: "a", count: 200))
  }

  @Test func aFailureWithoutAReasonSaysJustThat() {
    #expect(Panel.lineHelp(name: "edrin", status: .failed(" \n"), usageFailure: nil) == "edrin: Status unavailable")
  }

  @Test func otherLinesKeepTheirTooltip() {
    #expect(
      Panel.lineHelp(name: "edrin", status: loggedIn, usageFailure: .httpStatus(429))
        == "edrin: Usage unavailable (HTTP 429)")
    #expect(Panel.lineHelp(name: "edrin", status: nil, usageFailure: nil) == "edrin: Checking…")
  }
}
