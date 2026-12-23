import Foundation
import Testing

/// Runs a nonisolated test on threads of its own. A living `TestStore` sends every job of Swift's global executor to
/// the main thread, so `nonisolated` and `@concurrent` alone leave a long test there, in the way of all others.
/// In a `@MainActor` suite the test has to be `@concurrent` as well.
nonisolated struct OffTheMainThread: TestTrait, TestScoping {
  @concurrent
  func provideScope(
    for test: Test, testCase: Test.Case?, performing function: @Sendable @concurrent () async throws -> Void
  ) async throws {
    try await withTaskExecutorPreference(OwnThreads.shared) { try await function() }
  }
}

extension Trait where Self == OffTheMainThread {
  nonisolated static var offTheMainThread: Self { Self() }
}

nonisolated private final class OwnThreads: TaskExecutor {
  static let shared = OwnThreads()

  private let queue = DispatchQueue(label: "net.ninjaapps.kage.tests.off-the-main-thread", attributes: .concurrent)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
  }
}
