import Foundation
import Sharing
import SupacodeSettingsShared

/// The host's record of every add, clone and home request a viewer sent, keyed
/// by the viewer's operation id and journaled before any reply goes out (on
/// disk before its job starts), so a retried or delayed copy never runs twice
/// and a restart can finish or fail what was running. Pure; `HostRepositoryOperationsFeature` runs the jobs.
/// Modelled in `formal/remote-add-repository/AddRepository.tla` (`hOps`).
nonisolated struct HostRepositoryJournal: Codable, Equatable, Sendable {
  enum Phase: String, Codable, Equatable, Sendable {
    case running
    case registering
    case done
    case failed
  }

  struct Entry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var kind: HostRepositoryRequest.Kind
    var targetPath: String
    var phase: Phase
    var message: String?
    /// A clone's temporary folder beside its destination, removed on failure.
    var stagingPath: String?
    var receivedAt: Date
  }

  /// What the host's disk and sidebar say about a request's target.
  struct Target: Equatable, Sendable {
    var path: String
    var isRegistered: Bool
    var exists: Bool
    var isDirectory: Bool
    /// For a clone: the folder it goes into exists.
    var parentIsDirectory: Bool
  }

  enum Job: Equatable, Sendable {
    case register(UUID, path: String)
    case clone(UUID, url: String, branch: String?, staging: String, destination: String)
  }

  /// A request older than this is never started: its entry may have been pruned.
  static let requestLifetime: TimeInterval = 24 * 60 * 60
  /// Finished entries are kept this long.
  static let retention: TimeInterval = 7 * 24 * 60 * 60
  static let stagingPrefix = ".kage-clone-"

  var entries: [Entry] = []

  func entry(_ id: UUID) -> Entry? {
    entries.first { $0.id == id }
  }

  /// Journals `request` (once per operation id) and returns the job to start, if any.
  mutating func receive(_ request: HostRepositoryRequest, target: Target, now: Date) -> Job? {
    guard entry(request.operationID) == nil else { return nil }
    guard now.timeIntervalSince(request.createdAt) <= Self.requestLifetime else { return nil }
    var entry = Entry(
      id: request.operationID, kind: request.kind, targetPath: target.path, phase: .failed, receivedAt: now)
    let job: Job?
    if let failure = failure(for: request, target: target) {
      entry.message = failure
      job = nil
    } else if request.kind == .home, target.isRegistered {
      entry.phase = .done
      job = nil
    } else if request.kind == .clone {
      let parent = (target.path as NSString).deletingLastPathComponent
      let staging = Self.stagingPath(parent: parent, id: request.operationID)
      entry.phase = .running
      entry.stagingPath = staging
      job = .clone(
        request.operationID, url: request.url ?? "", branch: request.branch, staging: staging,
        destination: target.path)
    } else {
      entry.phase = .registering
      job = .register(request.operationID, path: target.path)
    }
    entries.append(entry)
    return job
  }

  /// The clone ended: a success moves on to registering, a failure is final.
  mutating func cloneFinished(_ id: UUID, error: String?) -> Job? {
    guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].phase == .running else { return nil }
    entries[index].stagingPath = nil
    guard error == nil else {
      entries[index].phase = .failed
      entries[index].message = error
      return nil
    }
    entries[index].phase = .registering
    return .register(id, path: entries[index].targetPath)
  }

  mutating func registered(_ id: UUID, error: String?) {
    guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].phase == .registering else { return }
    entries[index].phase = error == nil ? .done : .failed
    entries[index].message = error
  }

  /// After the host's Kage starts: a clone that was running failed with it
  /// (its staging folder is returned for deletion); a registration is redone.
  mutating func recoverAfterLaunch() -> (staleStaging: [String], jobs: [Job]) {
    var staging: [String] = []
    var jobs: [Job] = []
    for index in entries.indices {
      switch entries[index].phase {
      case .running:
        if let path = entries[index].stagingPath { staging.append(path) }
        entries[index].phase = .failed
        entries[index].stagingPath = nil
        entries[index].message = "Kage quit before the clone finished."
      case .registering:
        jobs.append(.register(entries[index].id, path: entries[index].targetPath))
      case .done, .failed:
        break
      }
    }
    return (staging, jobs)
  }

  mutating func prune(now: Date) {
    entries.removeAll { entry in
      (entry.phase == .done || entry.phase == .failed) && now.timeIntervalSince(entry.receivedAt) > Self.retention
    }
  }

  static func stagingPath(parent: String, id: UUID) -> String {
    parent + "/" + stagingPrefix + id.uuidString
  }

  /// Only folders this journal names a staging folder, never anything else.
  static func isStagingPath(_ path: String) -> Bool {
    URL(filePath: path).lastPathComponent.hasPrefix(stagingPrefix)
  }

  private func failure(for request: HostRepositoryRequest, target: Target) -> String? {
    let busy = entries.contains { $0.targetPath == target.path && ($0.phase == .running || $0.phase == .registering) }
    if busy { return "\(target.path) is already being added." }
    switch request.kind {
    case .home:
      return nil
    case .add:
      if target.isRegistered { return "\(target.path) is already in the sidebar." }
      if !target.exists { return "No folder at \(target.path)." }
      if !target.isDirectory { return "\(target.path) is a file, not a folder." }
      return nil
    case .clone:
      if target.isRegistered { return "\(target.path) is already in the sidebar." }
      if target.exists { return "\(target.path) already exists." }
      if !target.parentIsDirectory {
        return "No folder at \((target.path as NSString).deletingLastPathComponent)."
      }
      return nil
    }
  }
}

nonisolated extension SupacodePaths {
  static var hostRepositoryJournalURL: URL {
    baseDirectory.appending(path: "host-operations.json", directoryHint: .notDirectory)
  }
}

nonisolated extension SharedReaderKey where Self == FileStorageKey<HostRepositoryJournal>.Default {
  static var hostRepositoryJournal: Self {
    Self[.fileStorage(SupacodePaths.hostRepositoryJournalURL), default: HostRepositoryJournal()]
  }
}
