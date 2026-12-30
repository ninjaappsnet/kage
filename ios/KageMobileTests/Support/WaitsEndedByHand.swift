import ConcurrencyExtras
import Dispatch

/// Ends waits from the main thread while nothing else runs on it. `TestClock.advance` is too slow there: away from the
/// main thread it first waits for sixty tasks of background priority, and on a busy Mac one advance held the main
/// thread for up to 13.7 seconds.
final class WaitsEndedByHand: Sendable {
  private struct State {
    var length: Duration?
    var waits: [AsyncStream<Never>.Continuation] = []
  }

  private let state = LockIsolated(State())
  private let isOver = DispatchSemaphore(value: 0)

  var count: Int { state.withValue { $0.waits.count } }

  func take(_ length: Duration) { state.withValue { $0.length = length } }

  /// Nil for a wait that isn't one of these.
  func begins(_ length: Duration) -> AsyncStream<Never>? {
    state.withValue { state in
      guard state.length == length else { return nil }
      let (stream, wait) = AsyncStream<Never>.makeStream()
      state.waits.append(wait)
      return stream
    }
  }

  func lasts(_ wait: AsyncStream<Never>) async throws {
    for await _ in wait {}
    try Task.checkCancellation()
    isOver.signal()
  }

  /// Every wait taken so far, and takes no more. False where one doesn't go on in time.
  func end(within time: DispatchTimeInterval) -> Bool {
    let waits = state.withValue { state in
      defer { state = State() }
      return state.waits
    }
    for wait in waits { wait.finish() }
    return waits.allSatisfy { _ in isOver.wait(timeout: .now() + time) == .success }
  }
}
