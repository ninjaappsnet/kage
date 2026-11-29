import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

@MainActor
struct RemoteKageSnapshotFetchCancellationTests {
  @Test(.dependencies) func aNewerFetchStopsTheOlderFetchsSSHCall() async {
    let clock = TestClock()
    let calls = LockIsolated(0)
    let olderCallStopped = LockIsolated(false)
    let store = TestStore(initialState: RemoteKageReadExplorer.onlineState()) {
      RemoteKageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(RemoteKageReadExplorer.now)
      $0.remoteKageClient.notificationCommand = { _, _, _, _, _ in }
      $0.remoteKageClient.snapshot = { _ in
        let call = calls.withValue { calls in
          calls += 1
          return calls
        }
        do {
          try await clock.sleep(for: .seconds(call == 1 ? 60 : 1))
        } catch {
          if call == 1 { olderCallStopped.setValue(true) }
          throw error
        }
        return RemoteKageReadExplorer.snapshot(unread: false)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.pollTick)
    await store.send(.notificationsRead(RemoteKagePollingFixtures.selection, notificationID: "n1"))
    await store.receive(\.notificationSyncSucceeded)
    await clock.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)

    #expect(calls.value == 2)
    #expect(olderCallStopped.value)
    await store.skipInFlightEffects(strict: false)
  }
}
