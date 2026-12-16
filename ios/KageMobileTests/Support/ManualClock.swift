import Dispatch
import Foundation
import Synchronization

final class ManualClock: Clock, Sendable {
  struct Instant: InstantProtocol {
    var offset = Duration.zero

    func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
    func duration(to other: Instant) -> Duration { other.offset - offset }
    static func < (left: Instant, right: Instant) -> Bool { left.offset < right.offset }
  }

  private struct Sleeper {
    var deadline: Instant
    var wake: CheckedContinuation<Void, any Error>
  }

  private struct Waits {
    var now = Instant()
    var sleepers: [UUID: Sleeper] = [:]
  }

  private let waits = Mutex(Waits())
  private let begun: AsyncStream<Bool>
  private let begins: AsyncStream<Bool>.Continuation

  init() { (begun, begins) = AsyncStream.makeStream() }

  var now: Instant { waits.withLock(\.now) }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
        add(Sleeper(deadline: deadline, wake: wake), id: id)
      }
    } onCancel: {
      let sleeper = waits.withLock { waits in waits.sleepers.removeValue(forKey: id) }
      sleeper?.wake.resume(throwing: CancellationError())
    }
  }

  private func add(_ sleeper: Sleeper, id: UUID) {
    waits.withLock { waits in
      if Task.isCancelled {
        sleeper.wake.resume(throwing: CancellationError())
      } else if sleeper.deadline <= waits.now {
        sleeper.wake.resume()
      } else {
        waits.sleepers[id] = sleeper
      }
    }
    begins.yield(true)
  }

  func hasSleeper(within seconds: Double = 30) async -> Bool {
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [begins] in begins.yield(false) }
    return await begun.first { _ in true } ?? false
  }

  @discardableResult
  func advance(by duration: Duration) -> Int {
    let woken = waits.withLock { waits in
      waits.now = waits.now.advanced(by: duration)
      let due = waits.sleepers.filter { $0.value.deadline <= waits.now }
      for id in due.keys { waits.sleepers[id] = nil }
      return due.values.map(\.wake)
    }
    for wake in woken { wake.resume() }
    return woken.count
  }
}
