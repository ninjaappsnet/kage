import Clocks

/// Keeps typing's idle time apart from the view connections' retries and rhythm, so a test lets either pass alone.
struct SplitClock: Clock {
  let typing = TestClock()
  let connections = TestClock()

  private static let longestConnectionWait = Duration.seconds(60)

  var now: TestClock<Duration>.Instant { connections.now }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: TestClock<Duration>.Instant, tolerance: Duration?) async throws {
    let wait = now.duration(to: deadline)
    guard wait > Self.longestConnectionWait else { return try await connections.sleep(until: deadline) }
    try await typing.sleep(for: wait)
  }
}
