import ComposableArchitecture
import Dependencies
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

private typealias Fixtures = RemoteKagePollingFixtures

extension Result {
  fileprivate var isFailure: Bool {
    if case .failure = self { return true }
    return false
  }
}

/// This Mac asking a remote host to add a folder, clone a repository or open a
/// Home terminal (`RemoteKageFeature` repository operations).
@MainActor
struct RemoteKageAddRepositoryTests {
  private let operationID = UUID(uuidString: "00000000-0000-0000-0000-00000000AD01")!
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let newPath = "/Users/ahmet/Developer/app"

  private func addRequest(_ path: String = "/Users/ahmet/Developer/app") -> HostRepositoryRequest {
    HostRepositoryRequest(operationID: operationID, createdAt: now, kind: .add, path: path)
  }

  private func cloneRequest() -> HostRepositoryRequest {
    HostRepositoryRequest(
      operationID: operationID, createdAt: now, kind: .clone, url: "https://github.com/o/app.git",
      parent: "/Users/ahmet/Developer")
  }

  private func homeRequest() -> HostRepositoryRequest {
    HostRepositoryRequest(operationID: operationID, createdAt: now, kind: .home)
  }

  nonisolated private static let operationID = UUID(uuidString: "00000000-0000-0000-0000-00000000AD01")!
  nonisolated private static let newPath = "/Users/ahmet/Developer/app"

  nonisolated private static func answer(_ phase: String?, message: String? = nil, target: String? = nil)
    -> HostRepositoryAnswer
  {
    HostRepositoryAnswer(
      operationID: operationID.uuidString, phase: phase, message: message, targetPath: target ?? newPath)
  }

  private func operation(
    _ phase: String, kind: String = "add", message: String? = nil, progress: String? = nil, target: String? = nil
  ) -> HostSnapshot.RepositoryOperation {
    HostSnapshot.RepositoryOperation(
      id: operationID.uuidString, kind: kind, targetPath: target ?? newPath, phase: phase, message: message,
      progress: progress)
  }

  private func snapshot(
    operations: [HostSnapshot.RepositoryOperation]?, withProject: Bool = false, workspaceID: String? = nil,
    homeTabs: [HostSnapshot.Tab]? = nil
  ) -> HostSnapshot {
    var snapshot = Fixtures.snapshot(tabs: [])
    snapshot.repositoryOperations = operations
    snapshot.homePath = "/Users/ahmet"
    if withProject {
      snapshot.repositories.append(
        HostSnapshot.Repository(
          id: newPath, name: "app", rootPath: newPath, workspaceID: workspaceID, isGitRepository: true, color: nil,
          worktrees: [
            HostSnapshot.Worktree(id: newPath, name: "main", path: newPath, isMain: true, isPinned: false, tabs: [])
          ]))
    }
    if let homeTabs {
      snapshot.repositories.append(
        HostSnapshot.Repository(
          id: "/Users/ahmet", name: "Home", rootPath: "/Users/ahmet", workspaceID: nil, isGitRepository: false,
          color: nil,
          worktrees: [
            HostSnapshot.Worktree(
              id: "folder:/Users/ahmet", name: "Home", path: "/Users/ahmet", isMain: true, isPinned: false,
              tabs: homeTabs)
          ]))
    }
    return snapshot
  }

  private func state(
    generation: Int = 1, lastSnapshot: HostSnapshot? = nil, operation: RemoteKageRepositoryOperation? = nil
  ) -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.$repositoryOperations.withLock { $0 = RemoteKageRepositoryOperations() }
    if let operation {
      state.$repositoryOperations.withLock { $0.insert(operation) }
    }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
      status: .online, lastSnapshot: lastSnapshot ?? snapshot(operations: []), lastUpdated: now)
    state.fetchGenerations[Fixtures.hostID] = generation
    return state
  }

  private func store(
    _ state: RemoteKageFeature.State? = nil,
    sent: LockIsolated<[HostRepositoryRequest]> = LockIsolated([]),
    reply: @escaping @Sendable (HostRepositoryRequest) throws -> HostRepositoryAnswer = { _ in
      throw RemoteKageError.unreachable("no answer")
    },
    clock: TestClock<Duration> = TestClock(),
    snapshots: [HostSnapshot] = []
  ) -> TestStoreOf<RemoteKageFeature> {
    let queue = LockIsolated(snapshots)
    let fallback = snapshot(operations: nil)
    let store = TestStore(initialState: state ?? self.state()) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.continuousClock = clock
      $0.uuid = .incrementing
      $0.remoteKageClient.snapshot = { _ in
        queue.withValue { $0.isEmpty ? fallback : $0.removeFirst() }
      }
      $0.remoteKageClient.newTab = { _, _, _, _, _ in }
      $0.remoteKageClient.repositoryCommand = { _, _, request in
        sent.withValue { $0.append(request) }
        return try reply(request)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  private func phase(_ store: TestStoreOf<RemoteKageFeature>) -> RemoteKageRepositoryOperation.Phase? {
    store.state.repositoryOperations[operationID]?.phase
  }

  // MARK: - R2: adding an existing folder.

  @Test func addingAFolderSendsItAndShowsItOnceTheHostReportsIt() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(
      sent: sent, reply: { _ in Self.answer("registering") },
      snapshots: [snapshot(operations: [operation("done")], withProject: true)])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(sent.value == [addRequest()])
    await store.receive(\.snapshotResponse)
    #expect(phase(store) == .added)
    let model = RemoteKageSidebarModel.make(hosts: store.state.hosts, hostStates: store.state.hostStates)
    #expect(model.revealTarget(for: RemoteKageSelection(hostID: Fixtures.hostID, worktreeID: newPath)) != nil)
  }

  // MARK: - R3: cloning shows the host's progress.

  @Test func aCloneShowsTheHostsProgressThenTheProject() async {
    let store = store(
      reply: { _ in Self.answer("running") },
      snapshots: [snapshot(operations: [operation("running", kind: "clone", progress: "Receiving objects:  42%")])])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, cloneRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    let running = store.state.repositoryOperations[operationID]
    #expect(running?.progress == "Receiving objects:  42%")
    #expect(running?.statusLine(hostName: "Mini") == "Cloning app… Receiving objects:  42%")
    await store.send(
      .snapshotResponse(
        Fixtures.hostID, .success(snapshot(operations: [operation("done", kind: "clone")], withProject: true)),
        generation: store.state.fetchGenerations[Fixtures.hostID]))
    #expect(phase(store) == .added)
  }

  // MARK: - R4: failures show the host's reason.

  @Test func aFailureTheHostJournaledShowsItsReason() async {
    let store = store(reply: { _ in Self.answer("failed", message: "/x already exists.") })
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .failed("/x already exists."))
    #expect(store.state.repositoryOperations[operationID]?.statusLine(hostName: "Mini") == "/x already exists.")
  }

  @Test func aCloneThatFailsOnTheHostShowsGitsReason() async {
    let store = store(
      reply: { _ in Self.answer("running") },
      snapshots: [snapshot(operations: [operation("failed", kind: "clone", message: "Repository not found.")])])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, cloneRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    #expect(phase(store) == .failed("Repository not found."))
  }

  @Test func aRefusalFromTheHostIsShownAsIs() async {
    let store = store(reply: { _ in
      HostRepositoryAnswer(operationID: Self.operationID.uuidString, phase: "refused", message: "Unsupported URL.")
    })
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .failed("Unsupported URL."))
  }

  // MARK: - R5: refused here before anything is sent.

  @Test func unsafeInputIsRefusedBeforeAnythingIsSent() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(sent: sent)
    var bad = cloneRequest()
    bad.url = "ext::sh -c x"
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, bad)))
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest("-oProxyCommand=x"))))
    #expect(sent.value.isEmpty)
    #expect(phase(store) == .failed(RemoteRepositoryInput.Problem.leadingHyphen(field: "path").message))
  }

  // MARK: - R6: an older host.

  @Test func anOlderHostAsksForAnUpdateByName() async {
    let store = store(reply: { _ in throw RemoteKageError.needsUpdate })
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .needsUpdate)
    #expect(
      store.state.repositoryOperations[operationID]?.statusLine(hostName: "Mini")
        == "Update Mini to add projects from here.")
  }

  @Test func anOlderHostsAnswersReadAsNeedsUpdate() {
    let unknownResource = RemoteKageCommandResult.error(
      exitCode: 1, stdout: "", stderr: "Error: Unknown resource: host-repository")
    let unknownCommand = RemoteKageCommandResult.error(
      exitCode: 64, stdout: "", stderr: "Error: Unexpected argument 'repo'")
    #expect(unknownResource == .needsUpdate)
    #expect(unknownCommand == .needsUpdate)
  }

  @Test func anOlderHostsRealCLIOutputReadsAsNeedsUpdate() {
    for name in ["supacode", "kage"] {
      let error = RemoteKageCommandResult.error(
        exitCode: 64, stdout: "",
        stderr: "Error: Unknown option '--op'\nUsage: \(name) host <subcommand>\n"
          + "  See '\(name) host --help' for more information.\n")
      #expect(error == .needsUpdate)
    }
  }

  // MARK: - R1 / R4: only proof settles an operation as failed.

  @Test func aCommandThatFailedOnTheWayIsRetriedAndALaterSnapshotSettlesIt() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    operations.answered(
      operationID, .failure(.commandFailed("Timed out waiting for response from Kage.")), generation: 1)
    #expect(operations[operationID]?.phase == .unknown)
    #expect(
      operations[operationID]?.statusLine(hostName: "Mini")
        == "Waiting for Mini: Timed out waiting for response from Kage.")
    _ = operations.applySnapshot(
      snapshot(operations: [operation("done")], withProject: true), hostID: Fixtures.hostID, generation: 2)
    #expect(operations[operationID]?.phase == .added)
  }

  @Test func anAnswerWithoutTheOperationIsNotProofOfAnything() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    operations.answered(
      operationID, .success(HostRepositoryAnswer(operationID: "other", phase: "failed", message: "x")), generation: 1)
    #expect(operations[operationID]?.phase == .unknown)
    #expect(RemoteKageRepositoryCommand.decodeAnswer("Last login: …").isFailure)
    if case .failure(let error) = RemoteKageRepositoryCommand.decodeAnswer("Last login: …") {
      #expect(error != .needsUpdate)
    }
  }

  @Test func onlyARefusalOrAMissingKageInstallIsFinal() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    operations.answered(
      operationID,
      .success(HostRepositoryAnswer(operationID: operationID.uuidString, phase: "refused", message: "Nope.")),
      generation: 1)
    #expect(operations[operationID]?.phase == .failed("Nope."))
    var missing = RemoteKageRepositoryOperations()
    missing.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    missing.answered(
      operationID, .failure(.commandFailed(RemoteKageCommandResult.notInstalledMessage)), generation: 1)
    #expect(missing[operationID]?.phase == .failed(RemoteKageCommandResult.notInstalledMessage))
  }

  @Test func aHostWithoutKageRunningSaysSoWhileItRetries() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    operations.answered(operationID, .failure(.kageNotRunning), generation: 1)
    #expect(operations[operationID]?.phase == .unknown)
    #expect(
      operations[operationID]?.statusLine(hostName: "Mini") == "Waiting for Mini: Kage isn't running there.")
  }

  @Test func anOperationSavedBeforeLaterFieldsExistedStillLoads() throws {
    var operation = RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .waiting)
    operation.retryCount = 2
    operation.revealed = true
    operation.lastProblem = "ssh timed out"
    var object = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(operation)) as? [String: Any])
    for key in ["retryCount", "revealed", "lastProblem"] { object[key] = nil }
    let older = try JSONSerialization.data(withJSONObject: object)
    let loaded = try JSONDecoder().decode(RemoteKageRepositoryOperation.self, from: older)
    #expect(loaded == RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .waiting))
  }

  // MARK: - R7: the new project is revealed.

  @Test func aDoneAnswerBeforeTheSnapshotHasTheProjectStillRevealsIt() async {
    @Shared(.remoteKageSidebarExpansion) var expansion
    $expansion.withLock { $0.setHost(Fixtures.hostID, expanded: false) }
    let store = store(
      reply: { _ in Self.answer("done") },
      snapshots: [snapshot(operations: [operation("done")], withProject: true)])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .added)
    await store.receive(\.snapshotResponse)
    #expect(expansion.isHostExpanded(Fixtures.hostID))
    #expect(store.state.repositoryOperations[operationID]?.revealed == true)
  }

  @Test func homeDoneBeforeTheSnapshotHasItStillSelectsIt() async {
    let store = store(
      reply: { _ in Self.answer("done", target: "/Users/ahmet") },
      snapshots: [snapshot(operations: [operation("done", kind: "home", target: "/Users/ahmet")], homeTabs: [])])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, homeRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    await store.receive(\.delegate.selectRemote)
  }

  @Test func theAddedProjectIsRevealedEvenWhenItsHostOrWorkspaceHidIt() async {
    @Shared(.remoteKageSidebarExpansion) var expansion
    @Shared(.remoteKageWorkspaceFilter) var filter
    $expansion.withLock { $0.setHost(Fixtures.hostID, expanded: false) }
    $filter.withLock { $0.setWorkspace("w1", for: Fixtures.hostID) }
    let store = store(
      reply: { _ in Self.answer("registering") },
      snapshots: [snapshot(operations: [operation("done")], withProject: true, workspaceID: nil)])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    #expect(expansion.isHostExpanded(Fixtures.hostID))
    #expect(filter.workspaceID(for: Fixtures.hostID) == nil)
  }

  // MARK: - R8: This Mac's heading runs the local flows.

  @Test func thisMacsHeadingOpensTheLocalFlows() {
    #expect(SidebarMachineHeadingCommand.addFolder.thisMacAction.is(\.setOpenPanelPresented))
    #expect(SidebarMachineHeadingCommand.cloneRepository.thisMacAction.is(\.requestCloneRepository))
    #expect(SidebarMachineHeadingCommand.homeTerminal.thisMacAction.is(\.openHomeTerminal))
  }

  @Test func theAddSheetSuggestsTheFolderHoldingTheHostsProjects() {
    #expect(RemoteKageAddRepositoryDefaults.parentFolder(in: snapshot(operations: [])) == "/Users/ahmet/Developer")
    var empty = snapshot(operations: [])
    empty.repositories = []
    #expect(RemoteKageAddRepositoryDefaults.parentFolder(in: empty) == "/Users/ahmet")
  }

  @Test func aHostsAddMenuOpensTheSheetAtTheFolderHoldingItsProjects() async {
    let store = store()
    await store.send(.repositoryOperations(.headingCommand(Fixtures.hostID, .addFolder)))
    #expect(store.state.addRepositoryDraft?.mode == .add)
    #expect(store.state.addRepositoryDraft?.path == "/Users/ahmet/Developer/")
    await store.send(.repositoryOperations(.headingCommand(Fixtures.hostID, .cloneRepository)))
    #expect(store.state.addRepositoryDraft?.mode == .clone)
    #expect(store.state.addRepositoryDraft?.parent == "/Users/ahmet/Developer")
  }

  @Test func submittingTheSheetSendsItsRequestAndClosesIt() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(sent: sent, reply: { _ in Self.answer("registering") })
    var draft = RemoteKageAddRepositoryDraft(hostID: Fixtures.hostID, mode: .clone)
    draft.url = " https://github.com/o/app.git "
    draft.parent = "~/Developer"
    draft.branch = ""
    await store.send(.repositoryOperations(.draftChanged(draft)))
    await store.send(.repositoryOperations(.draftSubmitted))
    await store.receive(\.repositoryOperations.answered)
    #expect(store.state.addRepositoryDraft == nil)
    #expect(sent.value.map(\.kind) == [.clone])
    #expect(sent.value.first?.url == "https://github.com/o/app.git")
    #expect(sent.value.first?.parent == "~/Developer")
    #expect(sent.value.first?.branch == nil)
    #expect(sent.value.first?.createdAt == now)
  }

  @Test func aSheetTheHostWouldRefuseStaysOpenWithTheReason() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(sent: sent)
    var draft = RemoteKageAddRepositoryDraft(hostID: Fixtures.hostID, mode: .add)
    draft.path = "Developer/app"
    await store.send(.repositoryOperations(.draftChanged(draft)))
    await store.send(.repositoryOperations(.draftSubmitted))
    #expect(store.state.addRepositoryDraft?.problem == RemoteRepositoryInput.Problem.notAbsolutePath.message)
    #expect(store.state.repositoryOperations.operations.isEmpty)
    #expect(sent.value.isEmpty)
  }

  // MARK: - R10: Home on a host.

  @Test func aHostsHomeButtonAsksForItsHome() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(sent: sent, reply: { _ in Self.answer("registering", target: "/Users/ahmet") })
    await store.send(.repositoryOperations(.headingCommand(Fixtures.hostID, .homeTerminal)))
    await store.receive(\.repositoryOperations.answered)
    #expect(sent.value.map(\.kind) == [.home])
  }

  @Test func homeOnAHostSelectsItsHomeAndOpensATabWhenItHasNone() async {
    let opened = LockIsolated<[String]>([])
    let store = store(
      reply: { _ in Self.answer("registering", target: "/Users/ahmet") },
      snapshots: [snapshot(operations: [operation("done", kind: "home", target: "/Users/ahmet")], homeTabs: [])])
    store.dependencies.remoteKageClient.newTab = { _, _, worktreeID, _, _ in opened.withValue { $0.append(worktreeID) }
    }
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, homeRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    let home = RemoteKageSelection(hostID: Fixtures.hostID, worktreeID: "folder:/Users/ahmet")
    await store.receive(\.delegate.selectRemote, home)
    await store.finish()
    #expect(opened.value == ["folder:/Users/ahmet"])
  }

  @Test func homeWithATabAlreadyOpenOnlySelectsIt() async {
    let opened = LockIsolated<[String]>([])
    let withTab = snapshot(
      operations: [operation("done", kind: "home", target: "/Users/ahmet")], homeTabs: [Fixtures.tab("t1")])
    let store = store(
      state(lastSnapshot: withTab), reply: { _ in Self.answer("done", target: "/Users/ahmet") }, snapshots: [withTab])
    store.dependencies.remoteKageClient.newTab = { _, _, worktreeID, _, _ in opened.withValue { $0.append(worktreeID) }
    }
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, homeRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.delegate.selectRemote)
    await store.finish()
    #expect(opened.value.isEmpty)
  }

  // MARK: - R1 in code: the orderings the model checks.

  @Test func noAnswerRetriesTheSameOperationUntilTheHostAnswers() async {
    let clock = TestClock()
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let attempts = LockIsolated(0)
    let store = store(
      sent: sent,
      reply: { _ in
        attempts.withValue { $0 += 1 }
        if attempts.value == 1 { throw RemoteKageError.unreachable("timed out") }
        return Self.answer("registering")
      }, clock: clock)
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .unknown)
    await clock.advance(by: .seconds(5))
    await store.receive(\.repositoryOperations.retry)
    await store.receive(\.repositoryOperations.answered)
    #expect(phase(store) == .waiting)
    #expect(sent.value.map(\.operationID) == [operationID, operationID])
  }

  @Test func aSnapshotFetchedBeforeTheAnswerCannotSettleAMissingEntry() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending))
    operations.answered(operationID, .success(Self.answer("registering")), generation: 3)
    let missing = snapshot(operations: [], withProject: true)
    _ = operations.applySnapshot(missing, hostID: Fixtures.hostID, generation: 3)
    #expect(operations[operationID]?.phase == .waiting)
    _ = operations.applySnapshot(missing, hostID: Fixtures.hostID, generation: 4)
    #expect(operations[operationID]?.phase == .added)
  }

  @Test func anOperationIsSettledOnlyByItsOwnHostsSnapshots() {
    var operations = RemoteKageRepositoryOperations()
    operations.insert(RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .waiting))
    _ = operations.applySnapshot(
      snapshot(operations: [operation("done")], withProject: true), hostID: Fixtures.otherHostID, generation: 9)
    #expect(operations[operationID]?.phase == .waiting)
  }

  @Test func anEntryPrunedWithoutTheProjectSettlesAsFailed() async {
    let store = store(reply: { _ in Self.answer(nil) }, snapshots: [snapshot(operations: [])])
    await store.send(.repositoryOperations(.submit(Fixtures.hostID, addRequest())))
    await store.receive(\.repositoryOperations.answered)
    await store.receive(\.snapshotResponse)
    if case .failed = phase(store) {} else { Issue.record("expected failed, got \(String(describing: phase(store)))") }
  }

  @Test func aSnapshotOutcomeBeforeTheAnswerWinsAndTheLateAnswerChangesNothing() async {
    let store = store(
      state(operation: RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .sending)))
    await store.send(
      .snapshotResponse(
        Fixtures.hostID, .success(snapshot(operations: [operation("done")], withProject: true)), generation: 1))
    #expect(phase(store) == .added)
    await store.send(.repositoryOperations(.answered(operationID, .failure(.unreachable("late")))))
    await store.send(.repositoryOperations(.answered(operationID, .success(Self.answer("registering")))))
    #expect(phase(store) == .added)
  }

  @Test func afterARestartPendingOperationsAreSentAgain() async {
    let sent = LockIsolated<[HostRepositoryRequest]>([])
    let store = store(
      state(operation: RemoteKageRepositoryOperation(hostID: Fixtures.hostID, request: addRequest(), phase: .waiting)),
      sent: sent, reply: { _ in Self.answer("registering") })
    await store.send(.repositoryOperations(.resume))
    await store.receive(\.repositoryOperations.answered)
    #expect(sent.value.map(\.operationID) == [operationID])
  }
}
