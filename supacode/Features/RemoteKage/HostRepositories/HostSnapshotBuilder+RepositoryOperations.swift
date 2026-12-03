import Foundation

nonisolated extension HostSnapshotBuilder {
  /// The journal as viewers read it, oldest first, with each running clone's progress.
  static func repositoryOperations(
    journal: HostRepositoryJournal, progress: [UUID: String]
  ) -> [HostSnapshot.RepositoryOperation] {
    journal.entries.map { entry in
      HostSnapshot.RepositoryOperation(
        id: entry.id.uuidString,
        kind: entry.kind.rawValue,
        targetPath: entry.targetPath,
        phase: entry.phase.rawValue,
        message: entry.message,
        progress: entry.phase == .running ? progress[entry.id] : nil
      )
    }
  }
}
