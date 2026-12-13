import ConcurrencyExtras
import Testing

struct OnMainSerialExecutor: SuiteTrait, TestScoping {
  private actor Turn {
    private var isTaken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
      guard isTaken else {
        isTaken = true
        return
      }
      await withCheckedContinuation { waiting.append($0) }
    }

    func give() {
      guard waiting.isEmpty else { return waiting.removeFirst().resume() }
      isTaken = false
    }
  }

  private static let turn = Turn()

  func provideScope(
    for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
  ) async throws {
    await Self.turn.take()
    let before = uncheckedUseMainSerialExecutor
    uncheckedUseMainSerialExecutor = true
    let outcome = await Result { try await function() }
    uncheckedUseMainSerialExecutor = before
    await Self.turn.give()
    try outcome.get()
  }
}

extension Trait where Self == OnMainSerialExecutor {
  static var onMainSerialExecutor: Self { Self() }
}
