import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import SwiftUI
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.serialized)
struct WorktreeRefreshScheduleTests {
  private let app = URL(filePath: "/tmp/kage-schedule/app")
  private let site = URL(filePath: "/tmp/kage-schedule/site")

  @Test(.dependencies) func launchListsEachRepositoryOnce() async {
    let kage = LaunchedKage(roots: [app, site])
    await kage.launch()
    #expect(kage.listing.listed.sorted { $0.path() < $1.path() } == [app, site])
  }

  @Test(.dependencies) func comingToTheFrontListsAtOnceAndThenEvery30Seconds() async {
    let kage = LaunchedKage(roots: [app, site])
    await kage.launch()

    await kage.send(.applicationDidBecomeActive)
    #expect(kage.listing.listed.count == 4)

    await kage.advance(by: 29)
    #expect(kage.listing.listed.count == 4)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 6)
    await kage.advance(by: 30)
    #expect(kage.listing.listed.count == 8)
  }

  @Test(.dependencies) func everyMinuteWhileKageNeverCameToTheFront() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()

    await kage.advance(by: 59)
    #expect(kage.listing.listed.count == 1)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 2)
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func everyMinuteAfterAnotherAppTookTheFront() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)
    await kage.send(.applicationDidResignActive)
    #expect(kage.listing.listed.count == 2)

    await kage.advance(by: 59)
    #expect(kage.listing.listed.count == 2)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func everyMinuteInFrontWhileTheWindowIsClosed() async {
    let kage = LaunchedKage(roots: [app])
    let window = KageWindow(of: kage)
    defer { window.forget() }
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)
    #expect(kage.listing.listed.count == 2)

    await window.leavesTheScreen()
    await kage.advance(by: 30)
    await window.leavesTheScreen()
    await kage.advance(by: 29)
    #expect(kage.listing.listed.count == 2)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 3)

    await window.comesBack()
    #expect(kage.listing.listed.count == 3)
    await kage.advance(by: 29)
    #expect(kage.listing.listed.count == 3)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 4)
  }

  @Test(.dependencies) func comingToTheFrontWithTheWindowClosedListsAtOnceAndThenEveryMinute() async {
    let kage = LaunchedKage(roots: [app])
    let window = KageWindow(of: kage)
    defer { window.forget() }
    await kage.launch()
    await window.leavesTheScreen()

    await kage.send(.applicationDidBecomeActive)
    #expect(kage.listing.listed.count == 2)
    await kage.advance(by: 59)
    #expect(kage.listing.listed.count == 2)
    await kage.advance(by: 1)
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func closingAnotherOfKagesWindowsChangesNothing() async {
    let kage = LaunchedKage(roots: [app])
    let window = KageWindow(of: kage, identifier: WindowID.settings)
    defer { window.forget() }
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)

    await window.leavesTheScreen()
    await kage.advance(by: 30)
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func everyMinuteOnceAWindowBehindOthersIsClosed() async {
    let kage = LaunchedKage(roots: [app])
    let window = KageWindow(of: kage)
    defer { window.forget() }
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)
    await window.comesBack()
    #expect(kage.interval == .seconds(30))
    await window.closesBehindOthers()
    #expect(kage.interval == .seconds(60))
    await window.comesBack()
    #expect(kage.interval == .seconds(30))
  }

  @Test(.dependencies) func theAppItselfTellsOfLaunchAndOfItsMainWindow() async {
    let app = AppOfKage(LaunchedKage(roots: [app]))
    defer { app.forget() }
    await app.launch()
    #expect(app.kage.listing.listed.count == 1)
    await app.comesToTheFront()
    #expect(app.kage.interval == .seconds(30))
    await app.window.leavesTheScreen()
    #expect(app.kage.interval == .seconds(60))
    await app.window.comesBack()
    #expect(app.kage.interval == .seconds(30))
  }

  @Test(.dependencies) func theAppItselfTellsWhenItComesToTheFront() async {
    let app = AppOfKage(LaunchedKage(roots: [app]))
    defer { app.forget() }
    await app.launch()
    #expect(app.kage.interval == .seconds(60))
    await app.comesToTheFront()
    #expect(app.kage.listing.listed.count == 2)
    #expect(app.kage.interval == .seconds(30))
  }

  @Test(.dependencies) func theAppItselfTellsWhenAnotherAppTakesTheFront() async {
    let app = AppOfKage(LaunchedKage(roots: [app]))
    defer { app.forget() }
    await app.launch()
    await app.comesToTheFront()
    await app.leavesTheFront()
    #expect(app.kage.interval == .seconds(60))
  }

  @Test(.dependencies, arguments: [ScenePhase.active, .inactive, .background])
  func aScenePhaseChangeNeitherStopsNorDoublesTheRefresh(_ phase: ScenePhase) async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)
    await kage.send(.scenePhaseChanged(phase))
    #expect(kage.listing.listed.count == 2)

    await kage.advance(by: 30)
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func aTickAlsoLooksForInstalledApps() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    await kage.advance(by: 1)
    let before = kage.sweeps.value
    await kage.advance(by: 60)
    await Task.yields(until: { kage.sweeps.value > before }, "a tick looks for installed apps")
    #expect(kage.sweeps.value == before + 1)
  }

  @Test(.dependencies) func aTickDuringARunningRefreshStartsNothingAndCancelsNothing() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    await kage.send(.applicationDidBecomeActive)
    kage.listing.hold()
    await kage.advance(by: 30)
    #expect(kage.listing.listed.count == 3)

    for _ in 0..<3 {
      await kage.advance(by: 30)
    }
    #expect(kage.listing.listed.count == 3)
    #expect(kage.listing.cancelled == 0)

    kage.listing.answer([.listed("main", in: app), .listed("new", in: app)], for: app)
    kage.listing.release()
    await kage.settle()
    #expect(kage.listing.listed.count == 3)
    #expect(kage.worktreeNames == ["main"])
    await kage.advance(by: 30)
    #expect(kage.listing.listed.count == 4)
    #expect(kage.worktreeNames == ["main", "new"])
  }

  @Test(.dependencies, arguments: [Duration.zero, .milliseconds(150)])
  func aTickDuringTheLaunchLoadLeavesItAlone(_ lateness: Duration) async {
    let kage = LaunchedKage(roots: [app], lateness: lateness)
    kage.listing.hold()
    await kage.launch()
    await kage.advance(by: 120)
    #expect(kage.ticks == 2)
    #expect(kage.listing.listed.count == 1)
    #expect(kage.listing.cancelled == 0)

    kage.listing.release()
    await kage.settle()
    #expect(kage.worktreeNames == ["main"])
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 2)
  }

  @Test(.dependencies) func comingToTheFrontDuringARefreshListsOnceMoreAfterIt() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 2)

    await kage.send(.applicationDidBecomeActive)
    await kage.send(.applicationDidResignActive)
    await kage.send(.applicationDidBecomeActive)
    #expect(kage.listing.listed.count == 2)
    #expect(kage.listing.cancelled == 0)

    kage.listing.release()
    await kage.settle()
    #expect(kage.listing.listed.count == 3)
  }

  @Test(.dependencies) func aRefreshTheUserAsksForStartsAtOnceDuringATimedOne() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 2)

    kage.listing.answer([.listed("main", in: app), .listed("new", in: app)], for: app)
    await kage.send(.refreshWorktreesRequested)
    #expect(kage.listing.listed.count == 3)
    kage.listing.release()
    await kage.settle()
    #expect(kage.listing.listed.count == 3)
    #expect(kage.worktreeNames == ["main", "new"])
  }

  @Test(.dependencies) func aRefreshTheUserAsksForDuringTheLaunchLoadRunsAfterIt() async {
    let kage = LaunchedKage(roots: [app])
    kage.listing.hold()
    await kage.launch()
    kage.listing.answer([.listed("main", in: app), .listed("new", in: app)], for: app)
    await kage.send(.refreshWorktreesRequested)
    #expect(kage.listing.listed.count == 1)
    #expect(kage.listing.cancelled == 0)

    kage.listing.release()
    await kage.settle()
    #expect(kage.listing.listed.count == 2)
    #expect(kage.worktreeNames == ["main", "new"])
  }

  @Test(.dependencies) func aRefreshTheUserAsksForNeverInterruptsTheLaunchLoad() async {
    let kage = LaunchedKage(roots: [app], remote: "devbox")
    kage.listing.hold()
    await kage.launch()

    await kage.send(.refreshWorktreesRequested)
    #expect(kage.listing.cancelled == 0)
    #expect(kage.repositories.isInitialLoadComplete == false)
    kage.listing.release()
    await kage.settle()
    #expect(kage.repositories.repositoryRoots.map(\.lastPathComponent) == ["app"])
  }

  @Test(.dependencies) func aProjectRemovedDuringARefreshStaysRemoved() async throws {
    let kage = LaunchedKage(roots: [app, site])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 4)

    try await kage.remove("site")
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app"])
    #expect(kage.repositories.repositoryRoots == [app])
    #expect(kage.saved == [app])
  }

  @Test(.dependencies) func theLastProjectRemovedDuringARefreshStaysRemoved() async throws {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.isWaiting)

    try await kage.remove("app")
    #expect(kage.projects == [])
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == [])
    #expect(kage.repositories.repositoryRoots == [])
    #expect(kage.saved == [])
  }

  @Test(.dependencies) func aProjectRemovedAfterARemoteSSHOneDuringARefreshStaysRemoved() async throws {
    let kage = LaunchedKage(roots: [app, site], remote: "devbox")
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)

    try await kage.removeTheRemoteSSHProject()
    try await kage.remove("site")
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app"])
    #expect(kage.saved == [app])
  }

  @Test(.dependencies) func twoRemovalsOfWhichTheFirstLeavesTheLocalProjectsDuringARefreshStay() async throws {
    let kage = LaunchedKage(roots: [app, site], remote: "devbox")
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)

    let remote = try #require(kage.repositories.repositories.first { $0.host != nil })
    await kage.send(.repositories(.repositoriesRemoved([remote.id], selectionWasRemoved: false)))
    try await kage.remove("site")
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app"])
  }

  @Test(.dependencies) func aProjectRemovedWhileOneKageCannotReadIsRemovedStaysRemoved() async throws {
    let kage = LaunchedKage(roots: [app, site])
    await kage.launch()
    kage.listing.hold()
    await kage.send(.repositories(.removeFailedRepository(RepositoryID("/tmp/kage-schedule/broken"))))
    #expect(kage.listing.isWaiting)

    try await kage.remove("site")
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app"])
    #expect(kage.saved == [app])
  }

  @Test(.dependencies, arguments: ProjectSource.allCases)
  func aProjectRemovedWhileAnotherIsAddedStaysRemovedAndTheNewOneStays(_ source: ProjectSource) async throws {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    await kage.add(site, from: source)

    try await kage.remove("app")
    #expect(kage.projects == [])
    kage.listing.release()
    await Task.yields(until: { kage.projects != [] }, "the new project is listed")
    await kage.settle()

    #expect(kage.projects == ["site"])
    #expect(kage.repositories.repositoryRoots == [site])
    await Task.yields(until: { kage.saved == [site] }, "only the new project is saved")
  }

  @Test(.dependencies) func aProjectRemovedWhileTheHomeTerminalOpensStaysRemoved() async throws {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    kage.start(.repositories(.openHomeTerminal))
    await Task.yields(until: { kage.listing.isWaiting }, "the projects are read for Home")

    try await kage.remove("app")
    kage.listing.release()
    await Task.yields(until: { kage.projects != [] }, "Home is listed")
    await kage.settle()

    #expect(kage.projects.contains("app") == false)
    #expect(kage.saved.contains(app) == false)
  }

  @Test(.dependencies) func aProjectRemovedAndAddedAgainDuringARefreshIsThere() async throws {
    let kage = LaunchedKage(roots: [app, site])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    try await kage.remove("site")
    await kage.finishAdding(site, beside: [app])
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app", "site"])
    #expect(kage.repositories.repositoryRoots == [app, site])
  }

  @Test(.dependencies) func aProjectAddedDuringTheLaunchLoadStays() async throws {
    let kage = LaunchedKage(roots: [app])
    kage.listing.hold()
    await kage.launch()
    await kage.finishAdding(site, beside: [app])
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app", "site"])
    #expect(kage.repositories.repositoryRoots == [app, site])
  }

  @Test(.dependencies) func aProjectAddedByAnotherMacDuringARefreshStays() async throws {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 2)

    await kage.finishAdding(site, beside: [app])
    kage.listing.release()
    await kage.settle()

    #expect(kage.projects == ["app", "site"])
  }

  @Test(.dependencies) func aTickWaitsForARemoteSSHRepositoryAndThenReadsItOnce() async {
    let kage = LaunchedKage(roots: [app], remote: "devbox")
    kage.remote.hold()
    await kage.launch()
    #expect(kage.remote.isWaiting)

    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 1)
    #expect(kage.remote.cancelled == 0)
    #expect(kage.count(of: \.repositories.resolveRemoteRepositories) == 1)

    kage.remote.release()
    await kage.settle()
    #expect(kage.count(of: \.repositories.remoteRepositoryResolved) == 1)
    await kage.advance(by: 60)
    #expect(kage.listing.listed.count == 2)
    #expect(kage.count(of: \.repositories.resolveRemoteRepositories) == 2)
    #expect(kage.count(of: \.repositories.remoteRepositoryResolved) == 2)
  }

  @Test(.dependencies) func theTimerGoesOnAfterRefreshesThatReplacedEachOther() async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    for _ in 0..<3 { await kage.send(.refreshWorktreesRequested) }
    #expect(kage.listing.cancelled == 2)
    #expect(kage.loads.isRunning)
    kage.listing.release()
    await kage.settle()
    await kage.expectTheNextTickToList()
  }

  @Test(.dependencies, arguments: [false, true])
  func theTimerGoesOnAfterWhoeverAskedForAReadGaveUp(_ beforeItStarted: Bool) async {
    let kage = LaunchedKage(roots: [app])
    await kage.launch()
    kage.listing.hold()
    let read = kage.start(.repositories(.reloadRepositories(animated: false)))
    if !beforeItStarted {
      await kage.settle()
      #expect(kage.listing.isWaiting)
    }
    read.cancel()
    await kage.settle()
    kage.listing.release()
    await kage.settle()
    await kage.expectTheNextTickToList()
  }

  @Test(.dependencies, arguments: [false, true])
  func theTimerGoesOnAfterWhoeverAskedForARemoteReadGaveUp(_ beforeItStarted: Bool) async {
    let kage = LaunchedKage(roots: [app], remote: "devbox")
    await kage.launch()
    kage.remote.hold()
    let read = kage.start(.repositories(.resolveRemoteRepositories))
    if !beforeItStarted {
      await kage.settle()
      #expect(kage.remote.isWaiting)
    }
    read.cancel()
    await kage.settle()
    kage.remote.release()
    await kage.settle()
    await kage.expectTheNextTickToList()
  }

  @Test(.dependencies) func theTimerGoesOnAfterReadsThatFailed() async {
    let kage = LaunchedKage(roots: [app], remote: "devbox")
    kage.listing.fail()
    kage.remote.fail()
    await kage.launch()
    await kage.expectTheNextTickToList()
    await kage.expectTheNextTickToList()
  }

  @Test(.dependencies) func theTimerGoesOnAfterThereWasNothingToRead() async {
    let kage = LaunchedKage(roots: [])
    await kage.launch()
    await kage.advance(by: 60)
    #expect(kage.listing.listed == [])
    #expect(kage.loads.isRunning == false)

    await kage.finishAdding(site, beside: [])
    await kage.expectTheNextTickToList()
  }

  @Test(.dependencies) func theTimerGoesOnAfterTheStateWasResetDuringARead() async {
    let kage = LaunchedKage(roots: [app], remote: "devbox")
    await kage.launch()
    kage.listing.hold()
    await kage.advance(by: 60)
    #expect(kage.listing.isWaiting)
    await kage.resetRepositories()
    kage.listing.release()
    await kage.settle()
    await kage.expectTheNextTickToList()
  }
}

enum ProjectSource: CaseIterable, Sendable {
  case folderPanel, nestedFolder, anotherMac
}

/// Kage behind its real app delegate, with a main window on screen.
@MainActor
private final class AppOfKage {
  let kage: LaunchedKage
  let window: KageWindow
  private let delegate = SupacodeAppDelegate()

  init(_ kage: LaunchedKage) {
    self.kage = kage
    window = KageWindow(of: kage, reportingTo: .default)
    delegate.appStore = kage.store
  }

  nonisolated deinit {}

  func launch() async {
    delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    await kage.settle()
  }

  func comesToTheFront() async {
    delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
    await kage.settle()
  }

  func leavesTheFront() async {
    delegate.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
    await kage.settle()
  }

  func forget() {
    delegate.appStore = nil
    window.forget()
  }
}

@MainActor
private final class KageWindow {
  private let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .titled, backing: .buffered, defer: false)
  private let center: NotificationCenter
  private let watch: (any NSObjectProtocol)?
  private let kage: LaunchedKage

  /// Watches a notification center of its own; the app's is watched by the app.
  init(of kage: LaunchedKage, identifier: String = WindowID.main, reportingTo center: NotificationCenter? = nil) {
    self.kage = kage
    self.center = center ?? NotificationCenter()
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.identifier = NSUserInterfaceItemIdentifier(identifier)
    window.orderFrontRegardless()
    watch = center == nil ? MainWindowWatch.run(kage.store, center: self.center) : nil
  }

  nonisolated deinit {}

  func leavesTheScreen() async {
    window.orderOut(nil)
    await report()
  }

  /// AppKit reports no change of occlusion for a window that nothing was seen of.
  func closesBehindOthers() async {
    window.orderOut(nil)
    await kage.settle()
  }

  func comesBack() async {
    window.orderFrontRegardless()
    await report()
  }

  func forget() {
    if let watch { center.removeObserver(watch) }
    window.identifier = nil
    window.close()
  }

  private func report() async {
    center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    await kage.settle()
  }
}

@MainActor
private final class LaunchedKage {
  let clock: SteppedClock
  let listing = ControlledListing()
  let remote = ControlledListing()
  let sweeps = LockIsolated(0)
  let loads = RepositoryLoads()
  let store: StoreOf<AppFeature>
  private let launchRoots: Int
  private let savedPaths: LockIsolated<[String]>
  private let isResetting: LockIsolated<Bool>
  private let actions: LockIsolated<[AppFeature.Action]>

  init(roots: [URL], remote host: String? = nil, lateness: Duration = .zero) {
    clock = SteppedClock(lateness: lateness)
    launchRoots = roots.count
    let savedPaths = LockIsolated(roots.map { $0.path(percentEncoded: false) })
    self.savedPaths = savedPaths
    let actions = LockIsolated<[AppFeature.Action]>([])
    self.actions = actions
    let isResetting = LockIsolated(false)
    self.isResetting = isResetting
    if let host {
      @Shared(.remoteRepositoryRoots) var remoteRoots
      let repository = TestRemoteRepo(host: RemoteHost(alias: host), remotePath: "/srv/app")
      $remoteRoots.withLock { $0 = [repository.id.rawValue] }
    }
    for root in roots { listing.answer([.listed("main", in: root)], for: root) }
    store = Store(initialState: AppFeature.State()) {
      AppFeature()
      Reduce<AppFeature.State, AppFeature.Action> { state, action in
        actions.withValue { $0.append(action) }
        if isResetting.value { state.repositories = RepositoriesFeature.State() }
        return .none
      }
    } withDependencies: { [clock, listing, remote, sweeps, loads] in
      $0[RepositoryLoads.self] = loads
      $0.continuousClock = clock
      $0.date = .constant(Date(timeIntervalSince1970: 1_000))
      $0.uuid = .incrementing
      $0.contentRuntime = ContentRuntime()
      $0.terminalClient.reapOrphanSessions = { _ in }
      $0.terminalClient.saveLayoutsWithAgents = { _ in }
      $0.repositoryPersistence.loadRoots = { savedPaths.value }
      $0.repositoryPersistence.saveRoots = { savedPaths.setValue($0) }
      $0.gitClient.repoRoot = { $0 }
      $0.gitClient.worktrees = { try await listing.worktreesOrFailure(for: $0) }
      $0.shellClient = .answering(after: remote)
      $0.openActionAvailability.installedActions = {
        sweeps.withValue { $0 += 1 }
        return [.finder]
      }
    }
  }

  nonisolated deinit {}

  var repositories: RepositoriesFeature.State {
    store.withState(\.repositories)
  }

  var projects: [String] {
    repositories.repositories.map(\.name)
  }

  var saved: [URL] {
    savedPaths.value.map { URL(filePath: $0) }
  }

  var interval: Duration? {
    store.withState(\.worktreeRefresh)?.interval
  }

  var ticks: Int {
    actions.value.count { if case .worktreeRefresh(.ticked) = $0 { true } else { false } }
  }

  var worktreeNames: [String] {
    repositories.repositories.flatMap { $0.worktrees.map(\.name) }
  }

  func launch() async {
    await send(.appLaunched)
  }

  func send(_ action: AppFeature.Action) async {
    store.send(action)
    await settle()
  }

  @discardableResult
  func start(_ action: AppFeature.Action) -> StoreTask {
    store.send(action)
  }

  func advance(by seconds: Int) async {
    var left = Duration.seconds(seconds)
    while left > .zero {
      await settle()
      let step = min(left, clock.untilSomeoneWakes ?? left)
      clock.advance(by: step)
      left -= step
    }
    await settle()
  }

  func remove(_ name: String) async throws {
    let project = try #require(repositories.repositories.first { $0.name == name && $0.host == nil })
    await send(.repositories(.requestDeleteRepository(project.id)))
    await send(.repositories(.alert(.presented(.confirmDeleteRepository(project.id)))))
  }

  func removeTheRemoteSSHProject() async throws {
    let project = try #require(repositories.repositories.first { $0.host != nil })
    await send(.repositories(.requestDeleteRepository(project.id)))
  }

  func add(_ root: URL, from source: ProjectSource) async {
    listing.answer([.listed("main", in: root)], for: root)
    let asked = listing.listed.count { $0 == root }
    switch source {
    case .folderPanel: store.send(.repositories(.openRepositories([root])))
    case .nestedFolder: store.send(.repositories(.addResolvedRoots([root])))
    case .anotherMac:
      store.send(
        .hostRepositoryOperations(.delegate(.register(UUID(), path: root.path(percentEncoded: false)))))
    }
    await Task.yields(until: { listing.listed.count { $0 == root } > asked }, "the new project is read")
  }

  /// What another Mac's request to add `root` ends in, while other reads may still run.
  func finishAdding(_ root: URL, beside others: [URL]) async {
    let added = Repository(
      id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: root.lastPathComponent,
      worktrees: [.listed("main", in: root)])
    await send(
      .repositories(
        .openRepositoriesFinished(
          Array(repositories.repositories) + [added], failures: [], invalidRoots: [], roots: others + [root])))
  }

  func resetRepositories() async {
    isResetting.setValue(true)
    await send(.refreshInstalledOpenActions)
    isResetting.setValue(false)
  }

  func expectTheNextTickToList(sourceLocation: SourceLocation = #_sourceLocation) async {
    #expect(loads.isRunning == false, sourceLocation: sourceLocation)
    let before = listing.listed.count
    await advance(by: 60)
    #expect(listing.listed.count == before + 1, sourceLocation: sourceLocation)
  }

  /// Until the timer sleeps, so its tick was dealt with, and every read has ended or is held.
  func settle(sourceLocation: SourceLocation = #_sourceLocation) async {
    await Task.yields(until: { isQuiet }, "Kage comes to rest", sourceLocation: sourceLocation)
    for _ in 0..<200 { await Task.yield() }
  }

  private var isQuiet: Bool {
    if let standing = store.withState(\.worktreeRefresh), !clock.isAsleep(for: standing.interval) { return false }
    if loads.isListing {
      return loads.listings == 1 && listing.isWaiting
        && listing.waitingCount >= min(launchRoots, repositories.repositoryRoots.count)
    }
    return !loads.isRunning || remote.isWaiting
  }

  func count<Value>(of action: CaseKeyPath<AppFeature.Action, Value>) -> Int {
    actions.value.count { $0.is(action) }
  }
}
