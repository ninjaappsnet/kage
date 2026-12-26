struct ReconnectSchedule: Equatable, Sendable {
  private static let delays: [Duration] = [1, 2, 4, 8, 16, 30].map { .seconds($0) }

  private var step = 0

  mutating func nextDelay() -> Duration {
    defer { step = min(step + 1, Self.delays.count - 1) }
    return Self.delays[step]
  }

  /// Two attempts or connections in a row didn't last.
  var hasFailedAgain: Bool { step > 1 }

  mutating func startAgain() { step = 0 }
}
