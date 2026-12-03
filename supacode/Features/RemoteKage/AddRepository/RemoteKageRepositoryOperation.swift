import Foundation
import Sharing
import SupacodeSettingsShared

/// One add, clone or home request this Mac sent a host, saved so it survives
/// this Mac restarting. Its phase follows `vState` in
/// `formal/remote-add-repository/AddRepository.tla`: only a host refusal, the
/// host's journal or a snapshot taken after the host answered settle it, and a
/// settled operation never changes again.
nonisolated struct RemoteKageRepositoryOperation: Codable, Equatable, Sendable, Identifiable {
  enum Phase: Codable, Equatable, Sendable {
    /// The request is on its way.
    case sending
    /// No answer (ssh failed, timed out, Kage not running): it is sent again.
    case unknown
    /// The host journaled it; its snapshots report the outcome.
    case waiting
    /// The host had no entry and the request was too old to run: the next
    /// snapshot taken after that answer decides by whether the project is there.
    case resolving
    case added
    case failed(String)
    case needsUpdate

    var isPending: Bool {
      switch self {
      case .sending, .unknown, .waiting, .resolving: true
      case .added, .failed, .needsUpdate: false
      }
    }
  }

  var hostID: RemoteKageHost.ID
  var request: HostRepositoryRequest
  var phase: Phase
  /// The folder that becomes the project, as the host resolved it.
  var targetPath: String?
  /// The host's last clone progress line.
  var progress: String?
  /// The host's fetch generation when it answered; only a snapshot fetched
  /// after it may read a missing journal entry as pruned.
  var answeredGeneration: Int?
  var retryCount = 0
  /// Why the last copy got no answer, shown while it is sent again.
  var lastProblem: String?
  /// The added project was shown here (revealed; Home also selected).
  var revealed = false

  var id: UUID { request.operationID }

  init(hostID: RemoteKageHost.ID, request: HostRepositoryRequest, phase: Phase) {
    self.hostID = hostID
    self.request = request
    self.phase = phase
  }

  var displayName: String {
    targetPath.map { URL(filePath: $0).lastPathComponent } ?? request.folderName
  }

  func statusLine(hostName: String) -> String {
    switch phase {
    case .sending: return "Sending to \(hostName)…"
    case .unknown: return lastProblem.map { "Waiting for \(hostName): \($0)" } ?? "Waiting for \(hostName)…"
    case .waiting, .resolving:
      switch request.kind {
      case .add: return "Adding \(displayName)…"
      case .clone: return "Cloning \(displayName)…" + (progress.map { " " + $0 } ?? "")
      case .home: return "Opening Home…"
      }
    case .added: return request.kind == .home ? "Home is open." : "Added \(displayName)."
    case .failed(let message): return message
    case .needsUpdate: return "Update \(hostName) to add projects from here."
    }
  }

  /// This copy got no answer: it is sent again.
  fileprivate mutating func noAnswer(_ problem: String) {
    guard phase == .sending else { return }
    phase = .unknown
    lastProblem = problem
  }

  /// Seconds before an unanswered request is sent again.
  var retryDelay: Int {
    [5, 10, 20, 40, 60][min(retryCount, 4)]
  }
}

nonisolated extension RemoteKageRepositoryOperation {
  /// Fields added after the first build default when an older file lacks them.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    hostID = try container.decode(RemoteKageHost.ID.self, forKey: .hostID)
    request = try container.decode(HostRepositoryRequest.self, forKey: .request)
    phase = try container.decode(Phase.self, forKey: .phase)
    targetPath = try container.decodeIfPresent(String.self, forKey: .targetPath)
    progress = try container.decodeIfPresent(String.self, forKey: .progress)
    answeredGeneration = try container.decodeIfPresent(Int.self, forKey: .answeredGeneration)
    retryCount = try container.decodeIfPresent(Int.self, forKey: .retryCount) ?? 0
    lastProblem = try container.decodeIfPresent(String.self, forKey: .lastProblem)
    revealed = try container.decodeIfPresent(Bool.self, forKey: .revealed) ?? false
  }
}

/// Every operation this Mac sent, persisted in `remote-operations.json`.
nonisolated struct RemoteKageRepositoryOperations: Codable, Equatable, Sendable {
  var operations: [RemoteKageRepositoryOperation] = []

  subscript(id: UUID) -> RemoteKageRepositoryOperation? {
    operations.first { $0.id == id }
  }

  func operations(on hostID: RemoteKageHost.ID) -> [RemoteKageRepositoryOperation] {
    operations.filter { $0.hostID == hostID }
  }

  /// Adds `operation`, replacing one with the same id.
  mutating func insert(_ operation: RemoteKageRepositoryOperation) {
    if let index = operations.firstIndex(where: { $0.id == operation.id }) {
      operations[index] = operation
    } else {
      operations.append(operation)
    }
  }

  mutating func remove(_ id: UUID) {
    operations.removeAll { $0.id == id }
  }

  mutating func update(_ id: UUID, _ change: (inout RemoteKageRepositoryOperation) -> Void) {
    guard let index = operations.firstIndex(where: { $0.id == id }) else { return }
    change(&operations[index])
  }

  /// The host's answer to one copy of the request. Ignored once settled. Only
  /// a refusal, the host's journal or a missing Kage install settles it as
  /// failed; anything else that isn't an answer is sent again.
  mutating func answered(_ id: UUID, _ result: Result<HostRepositoryAnswer, RemoteKageError>, generation: Int) {
    update(id) { operation in
      guard operation.phase.isPending else { return }
      switch result {
      case .success(let answer):
        guard answer.operationID == id.uuidString else {
          operation.noAnswer("The host answered a different request.")
          return
        }
        operation.lastProblem = nil
        if let target = answer.targetPath { operation.targetPath = target }
        switch answer.phase {
        case "done"?:
          operation.phase = .added
        case "failed"?, "refused"?:
          operation.phase = .failed(answer.message ?? "The host couldn't add it.")
        case nil:
          operation.phase = .resolving
          operation.answeredGeneration = generation
        default:
          if operation.phase == .sending || operation.phase == .unknown {
            operation.phase = .waiting
            operation.answeredGeneration = generation
          }
        }
      case .failure(.needsUpdate):
        operation.phase = .needsUpdate
      case .failure(.commandFailed(let message)) where RemoteKageRepositoryCommand.finalFailures.contains(message):
        operation.phase = .failed(message)
      case .failure(.commandFailed(let message)), .failure(.unreachable(let message)):
        operation.noAnswer(message)
      case .failure(.kageNotRunning):
        operation.noAnswer("Kage isn't running there.")
      }
    }
  }

  /// Settles this host's pending operations from its snapshot. Returns the ids
  /// that became added.
  mutating func applySnapshot(_ snapshot: HostSnapshot, hostID: RemoteKageHost.ID, generation: Int) -> [UUID] {
    guard let reported = snapshot.repositoryOperations else { return [] }
    let entries = Dictionary(reported.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var added: [UUID] = []
    for index in operations.indices where operations[index].hostID == hostID && operations[index].phase.isPending {
      let operation = operations[index]
      if let entry = entries[operation.id.uuidString] {
        operations[index].targetPath = entry.targetPath
        operations[index].progress = entry.progress
        switch entry.phase {
        case "done":
          operations[index].phase = .added
          added.append(operation.id)
        case "failed":
          operations[index].phase = .failed(entry.message ?? "The host couldn't add it.")
        default:
          break
        }
      } else if operation.phase == .waiting || operation.phase == .resolving,
        let answered = operation.answeredGeneration, generation > answered
      {
        let target = operation.targetPath ?? (operation.request.kind == .home ? snapshot.homePath : nil)
        if let target, snapshot.repositories.contains(where: { $0.rootPath == target }) {
          operations[index].phase = .added
          added.append(operation.id)
        } else {
          operations[index].phase = .failed("The host no longer knows about this request.")
        }
      }
    }
    return added
  }

  /// After this Mac's Kage starts: anything not settled is sent again, and a
  /// request waiting on a snapshot accepts any snapshot of this run.
  mutating func restartedAfterLaunch() {
    for index in operations.indices {
      switch operations[index].phase {
      case .sending, .waiting: operations[index].phase = .unknown
      case .resolving: operations[index].answeredGeneration = 0
      case .unknown, .added, .failed, .needsUpdate: break
      }
    }
  }
}

nonisolated extension SupacodePaths {
  static var remoteKageRepositoryOperationsFileURL: URL {
    configBaseDirectory.appending(path: "remote-operations.json", directoryHint: .notDirectory)
  }
}

nonisolated extension SharedReaderKey where Self == FileStorageKey<RemoteKageRepositoryOperations>.Default {
  static var remoteKageRepositoryOperations: Self {
    Self[.fileStorage(SupacodePaths.remoteKageRepositoryOperationsFileURL), default: RemoteKageRepositoryOperations()]
  }
}
