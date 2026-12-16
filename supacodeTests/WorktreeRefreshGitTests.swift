import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.serialized)
struct WorktreeRefreshGitTests {
  @Test(.dependencies, .timeLimit(.minutes(5)))
  func askingForARefreshTakesARemovedWorktreeAway() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let linked = try await fixture.add("gone")
    let kage = try await Kage(listing: fixture.workURL)
    #expect(kage.rows == ["gone", "main"])

    try await fixture.remove(linked)
    await kage.store.send(.repositories(.refreshWorktrees))
    await kage.isListed()

    #expect(kage.rows == ["main"])
    #expect(kage.rowsOtherMacsSee == ["main"])
  }

  @Test(.dependencies, .timeLimit(.minutes(5)))
  func comingToTheFrontTakesARemovedWorktreeAway() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let linked = try await fixture.add("gone")
    let kage = try await Kage(listing: fixture.workURL)

    try await fixture.remove(linked)
    await kage.store.send(.applicationDidBecomeActive)
    await kage.isListed()

    #expect(kage.rows == ["main"])
    #expect(kage.rowsOtherMacsSee == ["main"])
  }

  @Test(.dependencies, .timeLimit(.minutes(5)))
  func aWorktreeRemovedWhileKageIsNotInFrontLeavesWithTheNextRefresh() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let linked = try await fixture.add("gone")
    let kage = try await Kage(listing: fixture.workURL)
    #expect(kage.rowsOtherMacsSee == ["gone", "main"])

    try await fixture.remove(linked)
    await kage.theNextRefreshInTheBackground()

    #expect(kage.rows == ["main"])
    #expect(kage.rowsOtherMacsSee == ["main"])
  }

  @Test(.dependencies, .timeLimit(.minutes(5)))
  func aWorktreeDeletedAndPrunedWhileKageIsNotInFrontLeavesWithTheNextRefresh() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let linked = try await fixture.add("gone")
    let kage = try await Kage(listing: fixture.workURL)

    try FileManager.default.removeItem(at: linked)
    try await fixture.git("worktree", "prune")
    await kage.theNextRefreshInTheBackground()

    #expect(kage.rows == ["main"])
    #expect(kage.rowsOtherMacsSee == ["main"])
  }

  @Test(.dependencies, .timeLimit(.minutes(5)))
  func aWorktreeAddedWhileKageIsNotInFrontAppearsWithTheNextRefresh() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let kage = try await Kage(listing: fixture.workURL)
    #expect(kage.rows == ["main"])

    _ = try await fixture.add("new")
    await kage.theNextRefreshInTheBackground()

    #expect(kage.rows == ["main", "new"])
    #expect(kage.rowsOtherMacsSee == ["main", "new"])
  }

  @Test(.dependencies, .timeLimit(.minutes(5)))
  func aWorktreeGitStillListsShowsItsWorkingDirectoryAsMissing() async throws {
    let fixture = try await RefreshedRepository()
    defer { fixture.cleanup() }
    let linked = try await fixture.add("gone")
    let kage = try await Kage(listing: fixture.workURL)
    await kage.theNextRefreshInTheBackground()
    #expect(kage.missingRows == [])

    try FileManager.default.removeItem(at: linked)
    await kage.theNextRefreshInTheBackground()

    #expect(kage.rows == ["gone", "main"])
    #expect(kage.missingRows == ["gone"])
    #expect(kage.rowsOtherMacsSee == ["gone", "main"])
  }
}

@MainActor
private struct Kage {
  let store: TestStoreOf<AppFeature>
  private let clock = SteppedClock()

  init(listing root: URL) async throws {
    store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: { [clock] in
      $0.gitClient = .liveValue
      $0.continuousClock = clock
      $0.date = .constant(Date(timeIntervalSince1970: 1_000))
      $0.analyticsClient.capture = { _, _ in }
      $0.terminalClient.reapOrphanSessions = { _ in }
      $0.repositoryPersistence.loadRoots = { [root.path(percentEncoded: false)] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.appLaunched)
    await isListed()
  }

  func isListed() async {
    await store.receive(\.repositories.repositoriesLoaded, timeout: .seconds(20))
  }

  func theNextRefreshInTheBackground() async {
    await Task.yields(until: { clock.isAsleep(for: .seconds(60)) }, "the timer waits for its next tick")
    clock.advance(by: .seconds(60))
    await isListed()
  }

  var rows: [String] {
    store.state.repositories.sidebarItems.map { URL(filePath: $0.id.rawValue).lastPathComponent }.sorted()
  }

  var missingRows: [String] {
    store.state.repositories.sidebarItems.filter(\.isMissing)
      .map { URL(filePath: $0.id.rawValue).lastPathComponent }.sorted()
  }

  var rowsOtherMacsSee: [String] {
    HostSnapshotBuilder.build(HostSnapshotRuntime.inputs(state: store.state, runtime: ContentRuntime()))
      .repositories.flatMap(\.worktrees).map { URL(filePath: $0.path).lastPathComponent }.sorted()
  }
}

private struct RefreshedRepository {
  let containerURL = URL(filePath: "/tmp/kage-refresh-\(UUID().uuidString)", directoryHint: .isDirectory)
  var workURL: URL { containerURL.appending(path: "main", directoryHint: .isDirectory) }

  init() async throws {
    try FileManager.default.createDirectory(at: workURL, withIntermediateDirectories: true)
    try await git("init", "-b", "main")
    try await git("-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "--allow-empty", "-m", "init")
  }

  func add(_ name: String) async throws -> URL {
    let worktree = containerURL.appending(path: name, directoryHint: .isDirectory)
    try await git("worktree", "add", "-b", name, worktree.path(percentEncoded: false))
    return worktree
  }

  func remove(_ worktree: URL) async throws {
    try await git("worktree", "remove", "--force", "--force", worktree.path(percentEncoded: false))
  }

  func cleanup() {
    try? FileManager.default.removeItem(at: containerURL)
  }

  func git(_ arguments: String...) async throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = ["-C", workURL.path(percentEncoded: false)] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging([
      "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
    ]) { _, override in override }
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try await process.runToExit()
    try #require(process.terminationStatus == 0, "git \(arguments)")
  }
}
