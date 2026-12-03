import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Host side of adding a folder, cloning or adding the home folder from a
/// viewing Mac (`kage host repo`): input validation, the operation journal and
/// the job that runs it.
@MainActor
struct HostRepositoryRequestTests {
  private let operationID = UUID(uuidString: "00000000-0000-0000-0000-00000000AD01")!
  private let otherID = UUID(uuidString: "00000000-0000-0000-0000-00000000AD02")!
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let home = "/Users/host"

  private func addRequest(_ path: String, id: UUID? = nil, createdAt: Date? = nil) -> HostRepositoryRequest {
    HostRepositoryRequest(operationID: id ?? operationID, createdAt: createdAt ?? now, kind: .add, path: path)
  }

  private func cloneRequest(
    _ url: String, parent: String = "~/Developer", name: String? = nil, branch: String? = nil, id: UUID? = nil
  ) -> HostRepositoryRequest {
    HostRepositoryRequest(
      operationID: id ?? operationID, createdAt: now, kind: .clone, url: url, parent: parent, name: name,
      branch: branch)
  }

  private func target(
    _ path: String, registered: Bool = false, exists: Bool = true, directory: Bool = true, parent: Bool = true
  ) -> HostRepositoryJournal.Target {
    HostRepositoryJournal.Target(
      path: path, isRegistered: registered, exists: exists, isDirectory: directory, parentIsDirectory: parent)
  }

  private func freshState() -> HostRepositoryOperationsFeature.State {
    let state = HostRepositoryOperationsFeature.State()
    state.$journal.withLock { $0 = HostRepositoryJournal() }
    return state
  }

  // MARK: - R5: inputs that could reach ssh or git as options or shell text.

  @Test func pathsMustBeAbsoluteOrUnderHomeAndFreeOfControlCharacters() {
    #expect(RemoteRepositoryInput.path("/Users/host/app") == .success("/Users/host/app"))
    #expect(RemoteRepositoryInput.path("  ~/Developer/app ") == .success("~/Developer/app"))
    #expect(RemoteRepositoryInput.path("/Users/host/It's mine") == .success("/Users/host/It's mine"))
    #expect(RemoteRepositoryInput.path("-rf") == .failure(.leadingHyphen(field: "path")))
    #expect(RemoteRepositoryInput.path("relative/app") == .failure(.notAbsolutePath))
    #expect(RemoteRepositoryInput.path("/tmp/a\nb") == .failure(.controlCharacters(field: "path")))
    #expect(RemoteRepositoryInput.path("   ") == .failure(.empty(field: "path")))
  }

  @Test func cloneURLsAreLimitedToGitRemotesWithoutCredentials() {
    #expect(
      RemoteRepositoryInput.cloneURL("https://github.com/org/app.git") == .success("https://github.com/org/app.git"))
    #expect(RemoteRepositoryInput.cloneURL("git@github.com:org/app.git") == .success("git@github.com:org/app.git"))
    #expect(RemoteRepositoryInput.cloneURL("ssh://git@host/org/app") == .success("ssh://git@host/org/app"))
    #expect(RemoteRepositoryInput.cloneURL("--upload-pack=touch /tmp/x") == .failure(.leadingHyphen(field: "URL")))
    #expect(RemoteRepositoryInput.cloneURL("ext::sh -c touch% /tmp/x") == .failure(.unsupportedURL))
    #expect(RemoteRepositoryInput.cloneURL("file:///Users/host/app") == .failure(.unsupportedURL))
    #expect(RemoteRepositoryInput.cloneURL("https://token123@github.com/org/app") == .failure(.credentialsInURL))
    #expect(RemoteRepositoryInput.cloneURL("https://u:p@github.com/org/app") == .failure(.credentialsInURL))
    #expect(
      RemoteRepositoryInput.cloneURL("https://github.com/org/app\u{7}") == .failure(.controlCharacters(field: "URL")))
  }

  @Test func folderNamesAndBranchesCannotEscapeOrBecomeOptions() {
    #expect(RemoteRepositoryInput.folderName(nil) == .success(nil))
    #expect(RemoteRepositoryInput.folderName(" ") == .success(nil))
    #expect(RemoteRepositoryInput.folderName("my app") == .success("my app"))
    #expect(RemoteRepositoryInput.folderName("a/b") == .failure(.invalidFolderName))
    #expect(RemoteRepositoryInput.folderName("..") == .failure(.invalidFolderName))
    #expect(RemoteRepositoryInput.folderName("-x") == .failure(.leadingHyphen(field: "folder name")))
    #expect(RemoteRepositoryInput.branch("feature/x") == .success("feature/x"))
    #expect(RemoteRepositoryInput.branch("") == .success(nil))
    #expect(RemoteRepositoryInput.branch("-b") == .failure(.leadingHyphen(field: "branch")))
    #expect(RemoteRepositoryInput.branch("a b") == .failure(.invalidBranch))
    #expect(RemoteRepositoryInput.branch("a..b") == .failure(.invalidBranch))
  }

  @Test func theHostParsesWhatTheViewerSendsAndRefusesTheSameInputsAgain() throws {
    let clone = cloneRequest("https://github.com/org/app.git", name: "App", branch: "main")
    #expect(HostRepositoryRequest.parse(clone.params) == .success(clone))
    let add = addRequest("~/Developer/app")
    #expect(HostRepositoryRequest.parse(add.params) == .success(add))

    var forged = add.params
    forged["path"] = "-oProxyCommand=x"
    #expect(HostRepositoryRequest.parse(forged) == .failure(.leadingHyphen(field: "path")))
    var badURL = clone.params
    badURL["url"] = "ext::sh"
    #expect(HostRepositoryRequest.parse(badURL) == .failure(.unsupportedURL))
    var noOperation = add.params
    noOperation["op"] = "not-a-uuid"
    #expect(HostRepositoryRequest.parse(noOperation) == .failure(.empty(field: "operation id")))
  }

  @Test func theTargetIsTheExpandedPathTheClonedFolderOrHome() {
    #expect(addRequest("~/Developer/app").targetPath(home: home) == "/Users/host/Developer/app")
    #expect(cloneRequest("git@github.com:org/app.git").targetPath(home: home) == "/Users/host/Developer/app")
    #expect(cloneRequest("https://x/y/app.git", name: "Mine").targetPath(home: home) == "/Users/host/Developer/Mine")
    let homeRequest = HostRepositoryRequest(operationID: operationID, createdAt: now, kind: .home)
    #expect(homeRequest.targetPath(home: home) == home)
  }

  // MARK: - R1 / R2 / R4: the journal decides once per operation id.

  @Test func addingAnExistingFolderJournalsItAndRegistersIt() {
    var journal = HostRepositoryJournal()
    let job = journal.receive(addRequest("/Users/host/app"), target: target("/Users/host/app"), now: now)
    #expect(job == .register(operationID, path: "/Users/host/app"))
    #expect(journal.entry(operationID)?.phase == .registering)
  }

  @Test func aRepeatedOperationNeverRunsTwice() {
    var journal = HostRepositoryJournal()
    _ = journal.receive(
      cloneRequest("https://x/org/app.git"), target: target("/Users/host/Developer/app", exists: false), now: now)
    let again = journal.receive(
      cloneRequest("https://x/org/app.git"), target: target("/Users/host/Developer/app", exists: false), now: now)
    #expect(again == nil)
    #expect(journal.entries.count == 1)
  }

  @Test func aStaleOperationWithNoEntryIsNeverStarted() {
    var journal = HostRepositoryJournal()
    let old = now.addingTimeInterval(-HostRepositoryJournal.requestLifetime - 1)
    let job = journal.receive(
      addRequest("/Users/host/app", createdAt: old), target: target("/Users/host/app"), now: now)
    #expect(job == nil)
    #expect(journal.entry(operationID) == nil)
  }

  @Test func failuresAreJournaledSoALateCopyCannotStartThem() {
    var journal = HostRepositoryJournal()
    _ = journal.receive(addRequest("/missing"), target: target("/missing", exists: false), now: now)
    #expect(journal.entry(operationID)?.phase == .failed)
    #expect(journal.entry(operationID)?.message == "No folder at /missing.")
    let late = journal.receive(addRequest("/missing"), target: target("/missing"), now: now)
    #expect(late == nil)
    #expect(journal.entry(operationID)?.phase == .failed)
  }

  @Test func eachFailureNamesItsReason() {
    func message(_ request: HostRepositoryRequest, _ target: HostRepositoryJournal.Target) -> String? {
      var journal = HostRepositoryJournal()
      _ = journal.receive(request, target: target, now: now)
      return journal.entry(request.operationID)?.message
    }
    #expect(message(addRequest("/f"), target("/f", directory: false)) == "/f is a file, not a folder.")
    #expect(message(addRequest("/a"), target("/a", registered: true)) == "/a is already in the sidebar.")
    #expect(
      message(cloneRequest("https://x/app.git"), target("/Users/host/Developer/app"))
        == "/Users/host/Developer/app already exists.")
    #expect(
      message(cloneRequest("https://x/app.git"), target("/Users/host/Developer/app", exists: false, parent: false))
        == "No folder at /Users/host/Developer.")
  }

  @Test func aSecondOperationOnAFolderBeingClonedFails() {
    var journal = HostRepositoryJournal()
    let path = "/Users/host/Developer/app"
    _ = journal.receive(cloneRequest("https://x/app.git"), target: target(path, exists: false), now: now)
    let second = journal.receive(
      cloneRequest("https://x/app.git", id: otherID), target: target(path, exists: false), now: now)
    #expect(second == nil)
    #expect(journal.entry(otherID)?.phase == .failed)
  }

  @Test func homeAlreadyInTheSidebarIsDoneAtOnce() {
    var journal = HostRepositoryJournal()
    let request = HostRepositoryRequest(operationID: operationID, createdAt: now, kind: .home)
    #expect(journal.receive(request, target: target(home, registered: true), now: now) == nil)
    #expect(journal.entry(operationID)?.phase == .done)
  }

  @Test func aCloneStartsInAStagingFolderBesideItsDestination() {
    var journal = HostRepositoryJournal()
    let job = journal.receive(
      cloneRequest("https://x/app.git", branch: "dev"), target: target("/Users/host/Developer/app", exists: false),
      now: now)
    let staging = "/Users/host/Developer/.kage-clone-\(operationID.uuidString)"
    #expect(
      job
        == .clone(
          operationID, url: "https://x/app.git", branch: "dev", staging: staging,
          destination: "/Users/host/Developer/app"))
    #expect(journal.entry(operationID)?.phase == .running)
    #expect(journal.entry(operationID)?.stagingPath == staging)
  }

  @Test func aRegistrationKageCantReadLeavesTheSavedRootsAsTheyWere() async {
    let saved = LockIsolated<[[String]]>([])
    let outcome = await HostRepositoryRegistration.saveRoot(
      "/Users/host/app", loadRoots: { ["/Users/host/old"] },
      saveRoots: { roots in saved.withValue { $0.append(roots) } },
      load: { _ in RepositoriesFeature.RepositoriesLoadResult(repositories: [], failures: [], environmentError: nil) })
    #expect(!outcome.loaded)
    #expect(saved.value.last == ["/Users/host/old"])
    #expect(outcome.roots == [URL(filePath: "/Users/host/old")])
  }

  @Test func aRegistrationThatLoadsKeepsTheNewRoot() async {
    let saved = LockIsolated<[[String]]>([])
    let outcome = await HostRepositoryRegistration.saveRoot(
      "/Users/host/app", loadRoots: { ["/Users/host/old"] },
      saveRoots: { roots in saved.withValue { $0.append(roots) } },
      load: { _ in
        RepositoriesFeature.RepositoriesLoadResult(
          repositories: [],
          failures: [RepositoriesFeature.LoadFailure(rootID: RepositoryID("/Users/host/app"), message: "x")],
          environmentError: nil)
      })
    #expect(outcome.loaded)
    #expect(saved.value.last == ["/Users/host/old", "/Users/host/app"])
  }

  @Test func aRestartFailsARunningCloneAndFinishesARegistration() {
    var journal = HostRepositoryJournal()
    _ = journal.receive(
      cloneRequest("https://x/app.git"), target: target("/Users/host/Developer/app", exists: false), now: now)
    _ = journal.receive(addRequest("/Users/host/b", id: otherID), target: target("/Users/host/b"), now: now)
    let recovery = journal.recoverAfterLaunch()
    #expect(recovery.staleStaging == ["/Users/host/Developer/.kage-clone-\(operationID.uuidString)"])
    #expect(recovery.jobs == [.register(otherID, path: "/Users/host/b")])
    #expect(journal.entry(operationID)?.phase == .failed)
    #expect(journal.entry(otherID)?.phase == .registering)
  }

  @Test func finishedEntriesArePrunedOnlyAfterTheRetention() {
    var journal = HostRepositoryJournal()
    _ = journal.receive(addRequest("/missing"), target: target("/missing", exists: false), now: now)
    journal.prune(now: now.addingTimeInterval(HostRepositoryJournal.retention - 1))
    #expect(journal.entry(operationID) != nil)
    journal.prune(now: now.addingTimeInterval(HostRepositoryJournal.retention + 1))
    #expect(journal.entry(operationID) == nil)
  }

  @Test func theRequestLifetimeIsShorterThanTheRetention() {
    #expect(HostRepositoryJournal.requestLifetime < HostRepositoryJournal.retention)
  }

  // MARK: - R3 / R4: the job runs the real git clone.

  @Test(.timeLimit(.minutes(2)))
  func aCloneLandsAtItsDestinationAndIsRegistered() async throws {
    let fixture = try await GitFixture.make()
    defer { fixture.remove() }
    let destination = fixture.parent.appending(path: "app").path(percentEncoded: false)
    let request = cloneRequest(fixture.bareURL, parent: fixture.parent.path(percentEncoded: false))
    let store = TestStore(initialState: freshState()) {
      HostRepositoryOperationsFeature()
    } withDependencies: {
      $0[GitClientDependency.self] = .liveValue
      $0.date.now = now
    }
    store.exhaustivity = .off
    await store.send(.receive(request, target: target(destination, exists: false)))
    await store.receive(\.delegate.register, timeout: .seconds(60))
    #expect(store.state.journal.entry(operationID)?.phase == .registering)
    #expect(FileManager.default.fileExists(atPath: destination + "/README"))
    #expect(fixture.stagingFolders().isEmpty)
    await store.send(.registered(operationID, error: nil))
    #expect(store.state.journal.entry(operationID)?.phase == .done)
  }

  @Test(.timeLimit(.minutes(2)))
  func aFailedCloneLeavesNoFolderBehindAndSaysWhy() async throws {
    let fixture = try await GitFixture.make()
    defer { fixture.remove() }
    let destination = fixture.parent.appending(path: "nothing").path(percentEncoded: false)
    let request = cloneRequest(
      fixture.root.appending(path: "nothing.git").path(percentEncoded: false),
      parent: fixture.parent.path(percentEncoded: false))
    let store = TestStore(initialState: freshState()) {
      HostRepositoryOperationsFeature()
    } withDependencies: {
      $0[GitClientDependency.self] = .liveValue
      $0.date.now = now
    }
    store.exhaustivity = .off
    await store.send(.receive(request, target: target(destination, exists: false)))
    await store.receive(\.cloneFinished, timeout: .seconds(60))
    let entry = try #require(store.state.journal.entry(operationID))
    #expect(entry.phase == .failed)
    #expect(entry.message?.isEmpty == false)
    #expect(!FileManager.default.fileExists(atPath: destination))
    #expect(fixture.stagingFolders().isEmpty)
  }

  @Test func cloneProgressIsKeptForTheSnapshot() async {
    let store = TestStore(initialState: freshState()) {
      HostRepositoryOperationsFeature()
    }
    await store.send(.cloneProgress(operationID, "Receiving objects:  42%")) {
      $0.progress[operationID] = "Receiving objects:  42%"
    }
  }

  @Test func snapshotOperationsCarryPhaseReasonAndProgress() {
    var journal = HostRepositoryJournal()
    _ = journal.receive(
      cloneRequest("https://x/app.git"), target: target("/Users/host/Developer/app", exists: false), now: now)
    _ = journal.receive(addRequest("/missing", id: otherID), target: target("/missing", exists: false), now: now)
    let reported = HostSnapshotBuilder.repositoryOperations(journal: journal, progress: [operationID: "Receiving 42%"])
    #expect(
      reported == [
        HostSnapshot.RepositoryOperation(
          id: operationID.uuidString, kind: "clone", targetPath: "/Users/host/Developer/app", phase: "running",
          message: nil, progress: "Receiving 42%"),
        HostSnapshot.RepositoryOperation(
          id: otherID.uuidString, kind: "add", targetPath: "/missing", phase: "failed",
          message: "No folder at /missing.", progress: nil),
      ])
  }

  // MARK: - Findings from the 2026-12-02 verification.

  @Test func cloneURLsWhoseHostOrPathReadsAsAnOptionAreRefused() {
    for url in [
      "ssh://-oProxyCommand=touch%20x/o/app", "git@-oProxyCommand=x:o/app", "https://-x/o/app", "host:-x",
      "ssh://-user@host/o/app", "ssh://[-oProxyCommand=x]/o/app", "git@[-oProxyCommand=x]:o/app", "[-x]:o/app",
      "ssh://[%2Dx]/o/app", "[-x@host]:o/app", "[-oProxyCommand=x@h]:o/app", "ssh://%2Dx/o/app",
    ] {
      #expect(RemoteRepositoryInput.cloneURL(url) == .failure(.unsupportedURL), "\(url)")
    }
    #expect(RemoteRepositoryInput.cloneURL("git@github.com:o/app.git") == .success("git@github.com:o/app.git"))
  }

  @Test func aCloneWhoseNameWouldBeDotOrDotDotIsRefused() {
    let request = HostRepositoryRequest(
      operationID: operationID, createdAt: now, kind: .clone, url: "https://h/o/..git", parent: "/Users/host")
    #expect(request.validated() == .failure(.invalidFolderName))
  }

  @Test func aRefusalIsAnAnswerThatEchoesTheOperation() {
    let answer = HostRepositoryRuntime.refusal(
      params: ["op": operationID.uuidString], problem: .notAbsolutePath)
    #expect(
      answer
        == HostRepositoryAnswer(
          operationID: operationID.uuidString, phase: "refused",
          message: RemoteRepositoryInput.Problem.notAbsolutePath.message, targetPath: nil))
  }

  @Test(.timeLimit(.minutes(1)))
  func eachEntryIsOnDiskBeforeItsCloneStarts() async throws {
    let directory = URL(filePath: NSTemporaryDirectory()).appending(path: "kage-journal-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "host-operations.json")
    var state = HostRepositoryOperationsFeature.State()
    state.$journal = withDependencies {
      $0.defaultFileStorage = .fileSystem
    } operation: {
      Shared(wrappedValue: HostRepositoryJournal(), .fileStorage(url))
    }
    let onDiskAtStart = LockIsolated<[UUID: Bool]>([:])
    let store = TestStore(initialState: state) {
      HostRepositoryOperationsFeature()
    } withDependencies: {
      $0.date.now = now
      $0[GitClientDependency.self].cloneStream = { _, staging, _, _ in
        let id = UUID(
          uuidString: String(staging.lastPathComponent.dropFirst(HostRepositoryJournal.stagingPrefix.count)))
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if let id { onDiskAtStart.withValue { $0[id] = text.contains(id.uuidString) } }
        return AsyncThrowingStream { $0.finish(throwing: URLError(.badURL)) }
      }
    }
    store.exhaustivity = .off
    await store.send(
      .receive(cloneRequest("https://x/a.git", parent: "/tmp"), target: target("/tmp/a-kage-test", exists: false)))
    let second = cloneRequest("https://x/b.git", parent: "/tmp", id: otherID)
    await store.send(.receive(second, target: target("/tmp/b-kage-test", exists: false)))
    await store.finish(timeout: .seconds(10))
    #expect(onDiskAtStart.value == [operationID: true, otherID: true])
  }

  @Test(.timeLimit(.minutes(1)))
  func anAddedFoldersEntryIsOnDiskBeforeItIsRegistered() async throws {
    let directory = URL(filePath: NSTemporaryDirectory()).appending(path: "kage-journal-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "host-operations.json")
    var state = HostRepositoryOperationsFeature.State()
    state.$journal = withDependencies {
      $0.defaultFileStorage = .fileSystem
    } operation: {
      Shared(wrappedValue: HostRepositoryJournal(), .fileStorage(url))
    }
    let onDiskAtRegister = LockIsolated<[UUID: Bool]>([:])
    let recordAtRegister = Reduce<HostRepositoryOperationsFeature.State, HostRepositoryOperationsFeature.Action> {
      _, action in
      if case .delegate(.register(let id, _)) = action {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        onDiskAtRegister.withValue { $0[id] = text.contains(id.uuidString) }
      }
      return .none
    }
    let store = TestStore(initialState: state) {
      CombineReducers {
        HostRepositoryOperationsFeature()
        recordAtRegister
      }
    } withDependencies: {
      $0.date.now = now
    }
    store.exhaustivity = .off
    await store.send(.receive(addRequest("/Users/host/a"), target: target("/Users/host/a")))
    await store.receive(\.delegate.register, timeout: .seconds(10))
    await store.send(.registered(operationID, error: nil))
    await store.send(.receive(addRequest("/Users/host/b", id: otherID), target: target("/Users/host/b")))
    await store.receive(\.delegate.register, timeout: .seconds(10))
    #expect(onDiskAtRegister.value == [operationID: true, otherID: true])
  }

  @Test(.dependencies) @MainActor
  func aRequestTheHostRefusesIsAnsweredAsARefusal() throws {
    var fds: [Int32] = [0, 0]
    let created = fds.withUnsafeMutableBufferPointer { socketpair(AF_UNIX, SOCK_STREAM, 0, $0.baseAddress!) }
    try #require(created == 0)
    defer { close(fds[1]) }
    let store = Store(initialState: AppFeature.State()) { AppFeature() }
    HostRepositoryRuntime.respond(
      params: ["op": operationID.uuidString, "createdAt": "1800000000", "kind": "add", "path": "Developer/app"],
      clientFD: fds[0], store: store)
    let data = FileHandle(fileDescriptor: fds[1]).readDataToEndOfFile()
    let envelope = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(envelope["ok"] as? Bool == true)
    let row = try #require((envelope["data"] as? [[String: String]])?.first?["json"])
    #expect(
      try JSONDecoder().decode(HostRepositoryAnswer.self, from: Data(row.utf8))
        == HostRepositoryAnswer(
          operationID: operationID.uuidString, phase: "refused",
          message: RemoteRepositoryInput.Problem.notAbsolutePath.message))
  }

  // MARK: - R4 / R10: registering never touches the host's screen.

  @Test(.dependencies) func aRegistrationReachesTheHostsSidebarWithoutAnAlert() async {
    let folder = "/tmp/kage-wiring-\(UUID().uuidString)"
    let saved = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0[RepositoryPersistenceClient.self].loadRoots = { [] }
      $0[RepositoryPersistenceClient.self].saveRoots = { roots in saved.withValue { $0.append(roots) } }
      $0[GitClientDependency.self].rootDirectoryExists = { _ in true }
      $0[GitClientDependency.self].isGitRepository = { _ in false }
      $0[GitClientDependency.self].checkGitEnvironment = { nil }
    }
    store.exhaustivity = .off
    await store.send(.hostRepositoryOperations(.delegate(.register(operationID, path: folder))))
    await store.receive(\.repositories.openRepositoriesFinished)
    await store.receive(\.hostRepositoryOperations.registered)
    #expect(saved.value.last == [folder])
    #expect(store.state.repositories.alert == nil)
    #expect(store.state.repositories.repositories.contains { $0.rootURL.path(percentEncoded: false) == folder })
  }

  @Test func registeringAProjectKeepsTheHostsSelectionAndRaisesNoAlert() async {
    let existing = ActiveProjectsFixture.repository("alpha", branches: ["x"])
    var state = ActiveProjectsFixture.state([existing])
    let selected = WorktreeID("/tmp/alpha/x")
    state.selection = .worktree(selected)
    let added = ActiveProjectsFixture.repository("beta", branches: [])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off
    await store.send(
      .openRepositoriesFinished(
        [existing, added], failures: [], invalidRoots: [], roots: [existing.rootURL, added.rootURL]))
    #expect(store.state.selection == .worktree(selected))
    #expect(store.state.alert == nil)
    #expect(store.state.repositories.contains { $0.id == added.id })
  }
}

/// A bare repository with one commit, cloned by the job tests. Built off the
/// main actor: waiting on a process there lets the test host's SwiftUI re-enter.
private nonisolated struct GitFixture: Sendable {
  let root: URL
  let parent: URL
  var bareURL: String { root.appending(path: "app.git").path(percentEncoded: false) }

  static func make() async throws -> GitFixture {
    try await Task.detached { try GitFixture() }.value
  }

  private init() throws {
    root = URL(filePath: NSTemporaryDirectory()).appending(path: "kage-host-repo-\(UUID().uuidString)")
    parent = root.appending(path: "Developer")
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let work = root.appending(path: "work").path(percentEncoded: false)
    try Self.git(["init", "-q", work])
    try Data("hello\n".utf8).write(to: URL(filePath: work).appending(path: "README"))
    try Self.git(["-C", work, "add", "README"])
    try Self.git(["-C", work, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"])
    try Self.git(["clone", "-q", "--bare", work, bareURL])
  }

  func stagingFolders() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? [])
      .filter { $0.hasPrefix(".kage-clone-") }
  }

  func remove() {
    try? FileManager.default.removeItem(at: root)
  }

  private static func git(_ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
  }
}
