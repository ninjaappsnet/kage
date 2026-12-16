import ComposableArchitecture
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

/// A `wt ls` the test holds open, counted per repository.
nonisolated final class ControlledListing: Sendable {
  private struct State {
    var listed: [URL] = []
    var isHeld = false
    var fails = false
    var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
    var cancelled = 0
    var worktrees: [URL: [Worktree]] = [:]
  }

  private let state = LockIsolated(State())

  var listed: [URL] { state.value.listed }
  var cancelled: Int { state.value.cancelled }
  var isWaiting: Bool { waitingCount > 0 }
  var waitingCount: Int { state.value.waiting.count }

  func answer(_ worktrees: [Worktree], for root: URL) {
    state.withValue { $0.worktrees[root] = worktrees }
  }

  func hold() {
    state.withValue { $0.isHeld = true }
  }

  func fail() {
    state.withValue { $0.fails = true }
  }

  func worktreesOrFailure(for root: URL) async throws -> [Worktree] {
    let answer = await worktrees(for: root)
    if state.value.fails { throw CocoaError(.fileReadUnknown) }
    return answer
  }

  func release() {
    let waiting = state.withValue { state in
      defer { state.waiting = [:] }
      state.isHeld = false
      return Array(state.waiting.values)
    }
    for continuation in waiting { continuation.resume() }
  }

  func worktrees(for root: URL) async -> [Worktree] {
    let answer = state.withValue { state in
      state.listed.append(root)
      return state.worktrees[root] ?? []
    }
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let passes = state.withValue { state in
          guard state.isHeld, !Task.isCancelled else { return true }
          state.waiting[id] = continuation
          return false
        }
        if passes { continuation.resume() }
      }
    } onCancel: {
      let continuation = state.withValue { state in
        state.cancelled += 1
        return state.waiting.removeValue(forKey: id)
      }
      continuation?.resume()
    }
    return answer
  }
}

/// A test clock that says whether a sleeper of some length has lain down, so a
/// test never moves time past one that is still on its way there.
nonisolated final class SteppedClock: Clock, Sendable {
  typealias Instant = TestClock<Duration>.Instant

  private struct Sleeper {
    var length: Duration
    var deadline: Instant
    var continuation: CheckedContinuation<Void, any Error>
  }

  private struct State {
    var now = Instant()
    var sleepers: [UUID: Sleeper] = [:]
  }

  let minimumResolution: Duration = .zero
  private let state = LockIsolated(State())
  private let lateness: Duration

  /// `lateness` is how long, in real time, a sleeper takes to lie down again after the first time.
  init(lateness: Duration = .zero) {
    self.lateness = lateness
  }

  var now: Instant { state.value.now }

  func isAsleep(for length: Duration) -> Bool {
    state.value.sleepers.values.contains { $0.length == length }
  }

  var untilSomeoneWakes: Duration? {
    state.withValue { state in state.sleepers.values.map { state.now.duration(to: $0.deadline) }.min() }
  }

  func advance(by duration: Duration) {
    let awake = state.withValue { state in
      state.now = state.now.advanced(by: duration)
      let due = state.sleepers.filter { $0.value.deadline <= state.now }
      for id in due.keys { state.sleepers[id] = nil }
      return due.values.sorted { $0.deadline < $1.deadline }
    }
    for sleeper in awake { sleeper.continuation.resume() }
  }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    if now > Instant() { await Task.yields(for: lateness) }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let outcome: Result<Void, any Error>? = state.withValue { state in
          guard !Task.isCancelled else { return .failure(CancellationError()) }
          guard deadline > state.now else { return .success(()) }
          state.sleepers[id] = Sleeper(
            length: state.now.duration(to: deadline), deadline: deadline, continuation: continuation)
          return nil
        }
        if let outcome { continuation.resume(with: outcome) }
      }
    } onCancel: {
      state.withValue { $0.sleepers.removeValue(forKey: id) }?.continuation.resume(throwing: CancellationError())
    }
  }
}

nonisolated extension Task where Success == Never, Failure == Never {
  static func yields(for duration: Duration) async {
    let end = ContinuousClock.now.advanced(by: duration)
    while ContinuousClock.now < end { await Task.yield() }
  }

  /// Gives way until `condition` holds. The limit only ends a test that hangs: in the whole suite
  /// everything, on the main actor or off it, can take many seconds to get its turn.
  @MainActor
  static func yields(
    until condition: @MainActor () -> Bool, _ what: String, sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let start = ContinuousClock.now
    var turns = 0
    while !condition() {
      turns += 1
      let waited = ContinuousClock.now - start
      guard turns < 1_000 || waited < .seconds(20) else {
        Issue.record("Never happened in \(waited) and \(turns) turns: \(what)", sourceLocation: sourceLocation)
        return
      }
      await Task.yield()
    }
  }
}

extension ShellClient {
  /// Every command waits for `listing`, then answers with nothing.
  nonisolated static func answering(after listing: ControlledListing) -> ShellClient {
    let answer: @Sendable (URL) async throws -> ShellOutput = { executable in
      _ = try await listing.worktreesOrFailure(for: executable)
      return ShellOutput(stdout: "", stderr: "", exitCode: 0)
    }
    return ShellClient(
      run: { executable, _, _ in try await answer(executable) },
      runLoginImpl: { executable, _, _, _ in try await answer(executable) })
  }
}

extension Worktree {
  static func listed(_ name: String, in root: URL, isMissing: Bool = false) -> Worktree {
    let folder = root.appending(path: name, directoryHint: .isDirectory)
    return Worktree(
      id: WorktreeID(folder.path(percentEncoded: false)), name: name, detail: name, workingDirectory: folder,
      repositoryRootURL: root, isMissing: isMissing)
  }
}
