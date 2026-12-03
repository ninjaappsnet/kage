import ComposableArchitecture
import Foundation

/// Answers the `host-repository` socket query (`kage host repo`, run by a
/// viewing Mac over SSH): checks the request again, looks at the target on
/// this Mac's disk and sidebar, journals it (`HostRepositoryOperationsFeature`)
/// and replies with the journal entry. Never shows anything on this Mac's screen.
enum HostRepositoryRuntime {
  @MainActor
  static func respond(params: [String: String], clientFD: Int32, store: StoreOf<AppFeature>) {
    let request: HostRepositoryRequest
    switch HostRepositoryRequest.parse(params) {
    case .failure(let problem):
      return reply(refusal(params: params, problem: problem), clientFD: clientFD)
    case .success(let parsed):
      request = parsed
    }
    let home = HostRepositoryRegistration.standardized(
      FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false))
    let registered = Set(
      store.repositories.repositoryRoots.map { HostRepositoryRegistration.standardized($0.path(percentEncoded: false)) }
    )
    let target = Self.target(for: request, home: home, registeredRoots: registered)
    store.send(.hostRepositoryOperations(.receive(request, target: target)))
    let entry = store.hostRepositoryOperations.journal.entry(request.operationID)
    let answer = HostRepositoryAnswer(
      operationID: request.operationID.uuidString, phase: entry?.phase.rawValue, message: entry?.message,
      targetPath: entry?.targetPath ?? target.path)
    reply(answer, clientFD: clientFD)
  }

  private static func reply(_ answer: HostRepositoryAnswer, clientFD: Int32) {
    let json = (try? JSONEncoder().encode(answer)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["json": json]])
  }

  /// The answer to a request the host refuses before journaling it.
  nonisolated static func refusal(params: [String: String], problem: RemoteRepositoryInput.Problem)
    -> HostRepositoryAnswer
  {
    HostRepositoryAnswer(operationID: params["op"] ?? "", phase: "refused", message: problem.message)
  }

  nonisolated static func target(
    for request: HostRepositoryRequest, home: String, registeredRoots: Set<String>
  ) -> HostRepositoryJournal.Target {
    let path = request.targetPath(home: home)
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
    var parentIsDirectory: ObjCBool = false
    let parentExists = request.parentPath(home: home).map {
      FileManager.default.fileExists(atPath: $0, isDirectory: &parentIsDirectory)
    }
    return HostRepositoryJournal.Target(
      path: path, isRegistered: registeredRoots.contains(path), exists: exists, isDirectory: isDirectory.boolValue,
      parentIsDirectory: parentExists == true && parentIsDirectory.boolValue)
  }
}

/// Finishes or fails what was running when this Mac's Kage last quit. Skipped
/// inside the test host, which runs the app against the real home folder.
enum HostRepositoryLaunchRecovery {
  @MainActor
  static func run(_ store: StoreOf<AppFeature>) {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    store.send(.hostRepositoryOperations(.recoverAfterLaunch))
  }
}
