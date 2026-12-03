import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Runs the add, clone and home requests viewing Macs send this host
/// (`HostRepositoryRuntime`). Each request is journaled before the reply
/// (`HostRepositoryJournal`); a clone runs into a staging folder beside its
/// destination and is renamed into place only when git succeeds. Registering
/// the folder as a project is the app's job (`delegate(.register)`, handled by
/// `HostRepositoryRegistration`) and never touches this Mac's selection.
@Reducer
struct HostRepositoryOperationsFeature {
  @ObservableState
  struct State: Equatable {
    @Shared(.hostRepositoryJournal) var journal = HostRepositoryJournal()
    /// Each running clone's last git progress line, reported in the snapshot.
    var progress: [UUID: String] = [:]
  }

  enum Action: Equatable {
    case receive(HostRepositoryRequest, target: HostRepositoryJournal.Target)
    case cloneProgress(UUID, String)
    case cloneFinished(UUID, error: String?)
    case registered(UUID, error: String?)
    case recoverAfterLaunch
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      case register(UUID, path: String)
    }
  }

  @Dependency(GitClientDependency.self) private var gitClient
  @Dependency(\.date.now) private var now

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .receive(let request, let target):
        var job: HostRepositoryJournal.Job?
        let now = now
        state.$journal.withLock { journal in
          journal.prune(now: now)
          job = journal.receive(request, target: target, now: now)
        }
        return run(job, state)

      case .cloneProgress(let id, let line):
        state.progress[id] = line
        return .none

      case .cloneFinished(let id, let error):
        state.progress[id] = nil
        var job: HostRepositoryJournal.Job?
        state.$journal.withLock { job = $0.cloneFinished(id, error: error) }
        return run(job, state)

      case .registered(let id, let error):
        state.$journal.withLock { $0.registered(id, error: error) }
        return .none

      case .recoverAfterLaunch:
        var recovery: (staleStaging: [String], jobs: [HostRepositoryJournal.Job]) = ([], [])
        let now = now
        state.$journal.withLock { journal in
          recovery = journal.recoverAfterLaunch()
          journal.prune(now: now)
        }
        let staging = recovery.staleStaging.filter(HostRepositoryJournal.isStagingPath)
        let removeStaging: Effect<Action> = .run { _ in
          for path in staging where FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.removeItem(atPath: path)
          }
        }
        return .merge([removeStaging] + recovery.jobs.map { run($0, state) })

      case .delegate:
        return .none
      }
    }
  }

  /// Starts a job once its journal entry is on disk (the file storage
  /// otherwise delays a write that follows another within a second).
  private func run(_ job: HostRepositoryJournal.Job?, _ state: State) -> Effect<Action> {
    let journal = state.$journal
    switch job {
    case nil:
      return .none
    case .register(let id, let path):
      return .run { send in
        try? await journal.save()
        await send(.delegate(.register(id, path: path)))
      }
    case .clone(let id, let url, let branch, let staging, let destination):
      let cloneStream = gitClient.cloneStream
      return .run { send in
        try? await journal.save()
        let stagingURL = URL(filePath: staging)
        var throttle = WorktreeCreationProgressUpdateThrottle(stride: 4)
        do {
          var cloned = false
          for try await event in cloneStream(url, stagingURL, branch, nil) {
            switch event {
            case .outputLine(let line):
              let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
              if !text.isEmpty, throttle.recordLine() {
                await send(.cloneProgress(id, text))
              }
            case .finished:
              cloned = true
            }
          }
          guard cloned else { throw CloneFailure(message: "The clone produced no repository.") }
          try FileManager.default.moveItem(atPath: staging, toPath: destination)
          await send(.cloneFinished(id, error: nil))
        } catch {
          if HostRepositoryJournal.isStagingPath(staging), FileManager.default.fileExists(atPath: staging) {
            try? FileManager.default.removeItem(atPath: staging)
          }
          let message = (error as? CloneFailure)?.message ?? error.localizedDescription
          await send(.cloneFinished(id, error: message))
        }
      }
    }
  }

  private struct CloneFailure: Error {
    var message: String
  }
}
