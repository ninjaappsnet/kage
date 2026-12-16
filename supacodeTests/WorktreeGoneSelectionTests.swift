import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.serialized)
struct WorktreeGoneSelectionTests {
  @Test(.dependencies) func selectingAWorktreeWhoseFolderIsThereStartsItsTerminalAndAsksForNothing() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    await kage.select()
    #expect(kage.started.count == 1)
    #expect(kage.listing.listed == [])
  }

  @Test(.dependencies) func selectingAWorktreeWhoseFolderIsGoneStartsNothingAndRefreshesAtOnce() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.removeTheWorktree()
    await kage.select()
    #expect(kage.started == [])
    #expect(kage.hasTabs == false)
    #expect(kage.listing.listed.isEmpty == false)
    #expect(kage.worktreeNames == ["main"])
  }

  @Test(.dependencies) func selectingAWorktreeGitStillListsShowsItAsMissingAtOnce() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    await kage.select()
    #expect(kage.started == [])
    #expect(kage.isShownAsMissing)
  }

  @Test(.dependencies) func selectingAGoneWorktreeWithAnOpenTerminalRefreshesAtOnce() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    await kage.select()
    await kage.selectNothing()
    try kage.removeTheWorktree()
    await kage.select()
    #expect(kage.started.count == 1)
    #expect(kage.worktreeNames == ["main"])
  }

  @Test(.dependencies, arguments: NewTabSource.allCases)
  func askingForANewTabInAGoneWorktreeStartsNothingAndRefreshesAtOnce(_ source: NewTabSource) async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    await kage.select()
    #expect(kage.started.count == 1)
    let tabs = kage.tabCount
    try kage.removeTheWorktree()

    await kage.ask(for: source)

    #expect(kage.started.count == 1)
    #expect(kage.tabCount <= tabs)
    #expect(kage.listing.listed.isEmpty == false)
    #expect(kage.worktreeNames == ["main"])
  }

  @Test(.dependencies) func anotherMacStartingARestoredTabInAGoneWorktreeStartsNothing() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    await kage.select()
    let content = try #require(kage.started.first)
    kage.runtime.remove(content.contentID, tombstone: false)
    try kage.removeTheWorktree()

    let failure = HostTabRuntime.apply(
      .start(worktreeID: kage.worktree.id.rawValue, tabID: content.tabID.rawValue),
      worktree: kage.worktree, terminalManager: kage.manager, isSessionRunning: { _ in false })
    await kage.settle()

    #expect(failure == nil)
    #expect(kage.started.count == 1)
    #expect(kage.runtime.content(for: content.contentID) == nil)
    #expect(kage.worktreeNames == ["main"])
  }

  @Test(.dependencies) func aRestoredTabWhoseSessionStillRunsIsAttachedAgain() throws {
    let kage = try KageWithAWorktree(isSessionRunning: true)
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    #expect(kage.factory.make(kage.request(.restored)) != nil)
    #expect(kage.factory.make(kage.request(.tab)) == nil)
  }

  @Test func aSessionRunsOnlyWhileItsDaemonAnswers() throws {
    let sessions = try SessionSockets()
    defer { sessions.cleanup() }
    let content = ContentID(rawValue: UUID())
    #expect(sessions.client.isSessionRunning(content) == false)
    let daemon = try sessions.listen(for: content)
    #expect(sessions.client.isSessionRunning(content))
    #expect(sessions.client.isSessionRunning(content))
    close(daemon)
    #expect(sessions.hasSocket(for: content))
    #expect(sessions.client.isSessionRunning(content) == false)
  }

  @Test(.dependencies) func aRestoredTabWhoseDaemonWasKilledIsNotStartedInAGoneWorktree() throws {
    let sessions = try SessionSockets()
    defer { sessions.cleanup() }
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    let gate = WorktreeTerminalGate(folders: sessions.client, reportGone: { _ in })
    let content = ContentID(rawValue: UUID())
    let daemon = try sessions.listen(for: content)
    #expect(gate.admits(content, origin: .restored, in: kage.worktree))
    close(daemon)
    #expect(gate.admits(content, origin: .restored, in: kage.worktree) == false)
  }

  @Test func aSocketPathTooLongForASocketIsNoRunningSession() throws {
    let client = WorktreeFolderClient.live(environment: ["ZMX_DIR": "/tmp/" + String(repeating: "k", count: 120)])
    #expect(client.isSessionRunning(ContentID(rawValue: UUID())) == false)
  }

  @Test(.dependencies) func aSelectedWorktreeWhoseFolderComesBackStartsWithTheRefreshThatFindsIt() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    await kage.select()
    #expect(kage.isShownAsMissing)
    await kage.refresh()
    #expect(kage.started == [])

    try kage.bringTheFolderBack()
    await kage.refresh()
    #expect(kage.isShownAsMissing == false)
    #expect(kage.started.map(\.worktreeID) == [kage.worktree.id])
    #expect(kage.hasTabs)
    await kage.refresh()
    #expect(kage.started.count == 1)
  }

  @Test(.dependencies) func aWorktreeThatWasMissingWhenSelectedStartsWithTheRefreshThatFindsIt() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    await kage.refresh()
    await kage.select()
    #expect(kage.started == [])

    try kage.bringTheFolderBack()
    await kage.refresh()
    #expect(kage.started.map(\.worktreeID) == [kage.worktree.id])
  }

  @Test(.dependencies) func anOpenTabWhoseTerminalWasRefusedStartsWithTheRefreshThatFindsTheFolder() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    await kage.select()
    let content = try #require(kage.started.first)
    await kage.selectNothing()
    kage.runtime.remove(content.contentID, tombstone: false)
    try kage.deleteTheFolder()
    await kage.select()
    #expect(kage.started.count == 1)

    try kage.bringTheFolderBack()
    await kage.refresh()
    #expect(kage.started.count == 2)
    #expect(kage.started.last?.origin == .restored)
    #expect(kage.started.last?.contentID == content.contentID)
  }

  @Test(.dependencies) func aFolderOnlyGitStillSeesIsNotAskedForWithoutEnd() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    try kage.deleteTheFolder()
    kage.gitStillSeesTheFolder()
    await kage.select()
    let listed = kage.listing.listed.count
    await kage.settle()
    #expect(kage.started == [])
    #expect(kage.listing.listed.count == listed)
    #expect(listed <= 2)
  }

  @Test(.dependencies) func aSleepingTerminalWhoseSessionAndFolderAreGoneStaysAsleep() async throws {
    let kage = try KageWithAWorktree()
    defer { kage.cleanup() }
    let content = try #require(kage.factory.make(kage.request(.restored)))
    defer { content.tearDown() }
    try kage.removeTheWorktree()

    content.startSession(at: .fallback)
    await kage.settle()

    #expect(content.renderer == nil)
    #expect(kage.worktreeNames == ["main"])
  }

  @Test(.dependencies) func aRemoteSSHWorktreeIsNeverLookedForOnThisMac() async throws {
    let remote = RepositoriesFeature.remoteMainWorktree(host: RemoteHost(alias: "devbox"), remotePath: "/srv/kage-none")
    let kage = try KageWithAWorktree(and: remote)
    defer { kage.cleanup() }
    await kage.select(remote)
    #expect(kage.started.map(\.worktreeID) == [remote.id])
    #expect(kage.reportedGone == [])
    #expect(kage.listing.listed == [])
  }

  @Test(.dependencies) func aFolderProjectKeepsItsTerminals() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "kage-plain-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let plain = Worktree(
      id: Repository.folderWorktreeID(for: folder), kind: .folder, name: "plain", detail: "",
      workingDirectory: folder, repositoryRootURL: folder)
    let kage = try KageWithAWorktree(and: plain)
    defer { kage.cleanup() }
    await kage.select(plain)
    #expect(kage.started.map(\.worktreeID) == [plain.id])
    #expect(kage.reportedGone == [])
  }

  @Test func aFolderIsThereOnlyAsAFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kage-folder-\(UUID().uuidString)")
    let client = WorktreeFolderClient.liveValue
    #expect(client.exists(folder) == false)
    try Data().write(to: folder)
    #expect(client.exists(folder) == false)
    try FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(client.exists(folder))
  }
}

enum NewTabSource: CaseIterable, Sendable {
  case window, commandLine, terminalCommand, split, restart
}

/// zmx's directory with the sockets of sessions the test answers for.
private struct SessionSockets {
  private let directory = URL(filePath: "/tmp/kage-zmx-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

  init() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  private var environment: [String: String] { ["ZMX_DIR": directory.path(percentEncoded: false)] }

  var client: WorktreeFolderClient { .live(environment: environment) }

  func hasSocket(for content: ContentID) -> Bool {
    FileManager.default.fileExists(atPath: path(of: content))
  }

  func listen(for content: ContentID) throws -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(path(of: content).utf8)
    try #require(path.count < MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
    let daemon = socket(AF_UNIX, SOCK_STREAM, 0)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(daemon, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    try #require(bound == 0 && Darwin.listen(daemon, 8) == 0)
    return daemon
  }

  func cleanup() {
    try? FileManager.default.removeItem(at: directory)
  }

  private func path(of content: ContentID) -> String {
    HostTabSessions.socketPath(surfaceID: content.rawValue, env: environment)
  }
}

@MainActor
private final class KageWithAWorktree {
  let worktree: Worktree
  let listing = ControlledListing()
  let runtime = ContentRuntime()
  let manager: WorktreeTerminalManager
  let factory: LayoutContentFactory
  private let store: StoreOf<AppFeature>
  private let admitted = LockIsolated<[ContentRequest]>([])
  private let gone: LockIsolated<[Worktree.ID]>
  private let container: URL
  private let root: URL

  init(isSessionRunning: Bool = false, and other: Worktree? = nil) throws {
    container =
      FileManager.default.temporaryDirectory
      .appending(path: "kage-gone-\(UUID().uuidString)", directoryHint: .isDirectory).standardizedFileURL
    let root = container
    self.root = root
    let worktree = Worktree.listed("feature", in: root)
    self.worktree = worktree
    let main = Worktree.listed("main", in: root)
    for folder in [main, worktree].map(\.workingDirectory) {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    listing.answer([main, worktree], for: root)

    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = .inMemory
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    self.manager = manager
    let factory = withDependencies {
      $0[WorktreeFolderClient.self] = WorktreeFolderClient(
        exists: WorktreeFolderClient.liveValue.exists, isSessionRunning: { _ in isSessionRunning })
    } operation: {
      SupacodeApp.makeContentFactory(runtime: GhosttyRuntime(), terminalManager: manager)
    }
    self.factory = factory

    var listed = [
      Repository(
        id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: "repo",
        worktrees: [main, worktree])
    ]
    if let other {
      listed.append(
        Repository(
          id: RepositoryID(other.repositoryRootURL.path(percentEncoded: false)), rootURL: other.repositoryRootURL,
          name: other.name, worktrees: [other], isGitRepository: !other.isFolder, host: other.host))
    }
    var repositories = RepositoriesFeature.State(reconciledRepositories: listed)
    repositories.repositoryRoots = [root]
    repositories.isInitialLoadComplete = true
    let gone = LockIsolated<[Worktree.ID]>([])
    self.gone = gone
    var launched = AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    launched.worktreeRefresh = WorktreeRefreshSchedule.Standing()
    store = Store(initialState: launched) {
      AppFeature()
      Reduce<AppFeature.State, AppFeature.Action> { _, action in
        if case .worktreeRefresh(.folderGone(let id)) = action { gone.withValue { $0.append(id) } }
        return .none
      }
    } withDependencies: { [runtime, listing, admitted] in
      $0.uuid = .incrementing
      $0.continuousClock = ImmediateClock()
      $0.contentRuntime = runtime
      $0[WorktreeFolderClient.self] = .liveValue
      $0.terminalClient.send = { manager.handleCommand($0) }
      $0.gitClient.worktrees = { await listing.worktrees(for: $0) }
      $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        guard factory.make(request) != nil else { return nil }
        admitted.withValue { $0.append(request) }
        return InertTabContent(id: request.contentID, state: request.content)
      }
    }
    manager.appStore = store
  }

  nonisolated deinit {}

  var started: [ContentRequest] { admitted.value }

  var reportedGone: [Worktree.ID] { gone.value }

  var tabCount: Int {
    store.withState { $0.terminals.layouts[id: worktree.id]?.layout.panes.reduce(0) { $0 + $1.tabs.count } ?? 0 }
  }

  var hasTabs: Bool { tabCount > 0 }

  var worktreeNames: [String] {
    store.withState { $0.repositories.repositories.flatMap { $0.worktrees.map(\.name) } }
  }

  var isShownAsMissing: Bool {
    store.withState { $0.repositories.sidebarItems[id: worktree.id]?.isMissing == true }
  }

  func request(_ origin: ContentOrigin) -> ContentRequest {
    ContentRequest(
      worktreeID: worktree.id, tabID: TabID(rawValue: UUID()), contentID: ContentID(rawValue: UUID()),
      content: .terminal(TerminalContentState(workingDirectory: nil)), origin: origin)
  }

  func select(_ other: Worktree? = nil) async {
    store.send(.repositories(.selectWorktree((other ?? worktree).id)))
    await settle()
  }

  func selectNothing() async {
    store.send(.repositories(.selectWorktree(nil)))
    await settle()
  }

  func ask(for source: NewTabSource) async {
    switch source {
    case .window:
      store.send(.newTerminal)
    case .commandLine:
      store.send(.deeplink(.worktree(id: worktree.id, action: .tabNew(input: nil, id: nil))))
    case .terminalCommand:
      manager.handleCommand(
        .createTabWithInput(worktree, input: "ls", runSetupScriptIfNew: false, id: UUID(), focusing: false))
    case .split:
      manager.handleCommand(.splitFocusedPane(worktree, direction: .right))
    case .restart:
      guard let tab = started.first?.tabID else { return }
      manager.handleCommand(.restartTab(worktree, tabID: tab, resume: nil, focus: false))
    }
    await settle()
  }

  func removeTheWorktree() throws {
    try deleteTheFolder()
    listing.answer([.listed("main", in: root)], for: root)
  }

  func deleteTheFolder() throws {
    try FileManager.default.removeItem(at: worktree.workingDirectory)
    listing.answer([.listed("main", in: root), .listed("feature", in: root, isMissing: true)], for: root)
  }

  func bringTheFolderBack() throws {
    try FileManager.default.createDirectory(at: worktree.workingDirectory, withIntermediateDirectories: true)
    gitStillSeesTheFolder()
  }

  func gitStillSeesTheFolder() {
    listing.answer([.listed("main", in: root), .listed("feature", in: root)], for: root)
  }

  func refresh() async {
    store.send(.repositories(.refreshWorktrees))
    await settle()
  }

  func settle() async {
    for _ in 0..<2_000 { await Task.yield() }
  }

  func cleanup() {
    try? FileManager.default.removeItem(at: container)
  }
}
