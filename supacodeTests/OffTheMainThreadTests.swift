import ComposableArchitecture
import Foundation
import Testing

@Reducer
private struct Nothing {
  struct State: Equatable {}
  enum Action {}
}

@MainActor
struct OffTheMainThreadTests {
  @Test func theTraitWorksWhileATestStoreSendsEverythingToTheMainThread() async throws {
    let store = TestStore(initialState: Nothing.State()) { Nothing() }
    let wasOnMain = LockIsolated<[Bool]>([])
    let look: @Sendable @concurrent () async -> Void = {
      let isOnMain = pthread_main_np() == 1
      wasOnMain.withValue { $0.append(isOnMain) }
    }
    await look()
    try await OffTheMainThread().provideScope(for: #require(Test.current), testCase: nil, performing: look)
    #expect(wasOnMain.value == [true, false])
    withExtendedLifetime(store) {}
  }
}
