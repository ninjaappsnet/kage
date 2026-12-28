import Dispatch
import Testing

@testable import KageMobileKit

/// Keeps every answer of the app's SSH connections, and with it the closing that follows an answer, while the
/// connections themselves go on.
enum HeldAnswers {
  @MainActor
  static func during(_ steps: @MainActor () async throws -> Void) async rethrows {
    let isOver = DispatchSemaphore(value: 0)
    KageSSH.answeringLoop.execute { isOver.wait() }
    defer { isOver.signal() }
    try await steps()
  }
}

extension HoldingMac {
  /// Waits for what a real connection does on threads of its own.
  func becomes(within limit: Duration = .seconds(20), _ isTrue: @Sendable (HoldingMac) -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + limit
    while !isTrue(self), clock.now < end { await Task.yield() }
    return isTrue(self)
  }
}
