import ComposableArchitecture
import ConcurrencyExtras
import Darwin
import DependenciesTestSupport
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
extension ClaudeRequestTests {
  static let worktree = Worktree(
    id: WorktreeID("/tmp/repo/wt-claude-requests"), name: "wt-claude-requests", detail: "detail",
    workingDirectory: URL(filePath: "/tmp/repo/wt-claude-requests"), repositoryRootURL: URL(filePath: "/tmp/repo"))

  static func kage(showing surface: UUID) async -> (WorktreeTerminalManager, StoreOf<AppFeature>) {
    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = .inMemory
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    let repository = Repository(
      id: RepositoryID("/tmp/repo"), rootURL: URL(filePath: "/tmp/repo"), name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [worktree]))
    let store = Store(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(reconciledRepositories: [repository]),
        settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.contentRuntime = ContentRuntime()
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        InertTabContent(id: request.contentID, state: request.content)
      }
    }
    manager.appStore = store
    var events = manager.eventStream().makeAsyncIterator()
    manager.handleCommand(.createTab(worktree, runSetupScriptIfNew: false, id: surface, focusing: false))
    while let event = await events.next() {
      if case .surfaceCreated = event { break }
    }
    return (manager, store)
  }

  private static func ask(
    _ query: ClaudeRequestQuery, _ params: [String: String],
    _ kage: (manager: WorktreeTerminalManager, store: StoreOf<AppFeature>),
    _ requests: ClaudeRequests = .shared, _ changes: @escaping ClaudeChangeAccess.Read = ClaudeChangeAccess.live
  ) async throws -> [String: Any] {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    HostQueryRuntime.respond(
      resource: query.rawValue, params: params, clientFD: ends[0], terminalManager: kage.manager, store: kage.store,
      claudeRequests: requests, claudeChanges: changes)
    let end = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    var reply = Data()
    for try await byte in end.bytes { reply.append(byte) }
    return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
  }

  @Test(.timeLimit(.minutes(1))) func kageAnswersForItsOwnTabsWhileTheSwitchIsOn() async throws {
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      let surface = UUID()
      let kage = await Self.kage(showing: surface)
      @Shared(.answersClaudeFromDevices) var isOn
      let requests = ClaudeRequests.followingTheSwitches()
      let own = ["surfaceID": surface.uuidString]
      #expect(try await Self.ask(.owner, own, kage, requests)["ok"] as? Bool == false)
      $isOn.withLock { $0 = true }
      #expect(try await Self.ask(.owner, own, kage, requests)["ok"] as? Bool == true)
      #expect(try await Self.ask(.owner, ["surfaceID": UUID().uuidString], kage, requests)["ok"] as? Bool == false)
      #expect(try await Self.ask(.owner, [:], kage, requests)["ok"] as? Bool == false)
    }
  }

  @Test(.timeLimit(.minutes(1))) func theProjectOfAChangeIsTheFolderOfItsTabsWorktree() async throws {
    let surface = UUID()
    let kage = await Self.kage(showing: surface)
    #expect(
      kage.1.withState { $0.projectFolder(ofSurface: surface) }
        == Self.worktree.workingDirectory.path(percentEncoded: false))
    #expect(kage.1.withState { $0.projectFolder(ofSurface: UUID()) } == nil)
  }

  @Test(.timeLimit(.minutes(1))) func kageReadsAChangeForTheProjectOfItsTab() async throws {
    let surface = UUID()
    let kage = await Self.kage(showing: surface)
    let read = LockIsolated<[String]>([])
    let changes: ClaudeChangeAccess.Read = { message, project in
      read.withValue { $0 += [String(bytes: message, encoding: .utf8) ?? "", project] }
      return .failure(ClaudeChangeAccess.Problem(.outsideTheProject))
    }
    let params = ["surfaceID": surface.uuidString, "id": UUID().uuidString, "tool": "Edit", "message": "made up"]
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    #expect(try await Self.ask(.ask, params, kage, requests, changes)["ok"] as? Bool == false)
    #expect(read.value == ["made up", Self.worktree.workingDirectory.path(percentEncoded: false)])
  }

  @Test func whatATerminalReportsReachesTheList() async {
    let surface = UUID()
    let kage = await Self.kage(showing: surface)
    let host = kage.0.host(for: Self.worktree)
    host.registerSurfaceState(for: surface)
    let report = ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "Bash: ls")
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      host.handleProgramStatus(surfaceID: surface, report: report)
    }
    let waiting = ClaudeWaiting(kind: .permission, words: "Bash: ls")
    #expect(ClaudeWaits.shared.waiting(tab: surface, hasRequest: false) == waiting)
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      host.handleProgramStatusPromptReturned(surfaceID: surface)
    }
    #expect(ClaudeWaits.shared.waiting(tab: surface, hasRequest: false) == nil)
  }
}
