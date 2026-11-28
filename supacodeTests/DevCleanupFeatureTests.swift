import ComposableArchitecture
import Foundation
import Testing

@testable import supacode

@MainActor
struct DevCleanupFeatureTests {
  private static let start = Date(timeIntervalSince1970: 1_800_000_000)
  private static let host = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!, name: "Mini", username: "me", address: "mini")

  private nonisolated static func candidate(_ category: DevCleanupCategory, _ path: String, kilobytes: Int64)
    -> DevCleanupScript.Candidate
  {
    .init(category: category, kilobytes: kilobytes, path: path, detail: "")
  }

  private static func makeStore(
    _ state: DevCleanupFeature.State = DevCleanupFeature.State(),
    now: Date = start,
    client: DevCleanupClient = .testValue
  ) -> TestStoreOf<DevCleanupFeature> {
    TestStore(initialState: state) {
      DevCleanupFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.devCleanupClient = client
    }
  }

  // MARK: - Triggers

  @Test func aPullRequestThatTurnsMergedAsksForAScan() async {
    let store = Self.makeStore()
    await store.send(.pullRequestsObserved(["/wt/a": false])) {
      $0.pullRequestMerged = ["/wt/a": false]
    }
    await store.send(.pullRequestsObserved(["/wt/a": true])) {
      $0.pullRequestMerged = ["/wt/a": true]
    }
    await store.receive(\.delegate.requestScan, .merge)
  }

  @Test func aPullRequestFirstSeenAlreadyMergedDoesNotAsk() async {
    let store = Self.makeStore()
    await store.send(.pullRequestsObserved(["/wt/a": true])) {
      $0.pullRequestMerged = ["/wt/a": true]
    }
  }

  @Test func aWorktreeThatLosesItsPullRequestIsForgotten() async {
    var state = DevCleanupFeature.State()
    state.pullRequestMerged = ["/wt/a": true, "/wt/b": false]
    let store = Self.makeStore(state)
    await store.send(.pullRequestsObserved(["/wt/a": nil, "/wt/b": false])) {
      $0.pullRequestMerged = ["/wt/b": false]
    }
  }

  @Test func aDirectMergeAsksOnlyAfterABaselineAndNotTooOften() async {
    let answers = LockIsolated<[Set<String>]>([["/wt/b"], ["/wt/b", "/wt/c"]])
    var client = DevCleanupClient.testValue
    client.mergedWorktrees = { _, _ in answers.withValue { $0.removeFirst() } }
    let store = Self.makeStore(client: client)

    await store.send(.repositoryActivity(root: "/repo")) {
      $0.lastActivityCheck = ["/repo": Self.start]
    }
    await store.receive(\.directMergesLoaded) {
      $0.mergedByRepository = ["/repo": ["/wt/b"]]
    }
    // Within the interval: no second look.
    await store.send(.repositoryActivity(root: "/repo"))

    let later = Self.start.addingTimeInterval(DevCleanupFeature.activityInterval + 1)
    store.dependencies.date = .constant(later)
    await store.send(.repositoryActivity(root: "/repo")) {
      $0.lastActivityCheck = ["/repo": later]
    }
    await store.receive(\.directMergesLoaded) {
      $0.mergedByRepository = ["/repo": ["/wt/b", "/wt/c"]]
    }
    await store.receive(\.delegate.requestScan, .merge)
  }

  // MARK: - Scans

  @Test func aMergeScanIsSkippedWhenTheSettingIsOff() async {
    var state = DevCleanupFeature.State()
    state.$isEnabled.withLock { $0 = false }
    let store = Self.makeStore(state)
    await store.send(.scan(.merge, DevCleanupInputs(localRoots: ["/repo"])))
  }

  @Test func aMergeScanWithEnoughToFreeOpensTheReviewWithSafeGroupsTicked() async {
    var client = DevCleanupClient.testValue
    let received = LockIsolated<[DevCleanupTarget]>([])
    client.scan = { target in
      received.withValue { $0.append(target) }
      switch target {
      case .thisMac:
        return [
          Self.candidate(.mergedWorktreeBuildOutput, "/wt/a/node_modules", kilobytes: 300_000),
          Self.candidate(.packageCaches, "/Users/me/.npm/_cacache", kilobytes: 900_000),
        ]
      case .host:
        return [Self.candidate(.xcodeDerivedData, "/Users/me/Library/Developer/Xcode/DerivedData/X", kilobytes: 10)]
      }
    }
    var state = DevCleanupFeature.State()
    state.pullRequestMerged = ["/wt/a": true, "/wt/z": false]
    let store = Self.makeStore(state, client: client)
    let inputs = DevCleanupInputs(localRoots: ["/repo"], hosts: [.init(host: Self.host, repositoryRoots: ["/r"])])

    await store.send(.scan(.merge, inputs)) {
      $0.isScanning = true
    }
    let machines = [
      DevCleanupMachineScan(
        target: .thisMac(repositoryRoots: ["/repo"], mergedWorktrees: ["/wt/a"]),
        candidates: [
          Self.candidate(.mergedWorktreeBuildOutput, "/wt/a/node_modules", kilobytes: 300_000),
          Self.candidate(.packageCaches, "/Users/me/.npm/_cacache", kilobytes: 900_000),
        ]
      ),
      DevCleanupMachineScan(
        target: .host(Self.host, repositoryRoots: ["/r"]),
        candidates: [
          Self.candidate(.xcodeDerivedData, "/Users/me/Library/Developer/Xcode/DerivedData/X", kilobytes: 10)
        ]
      ),
    ]
    await store.receive(\.scanFinished) {
      $0.isScanning = false
      $0.lastOfferedAt = Self.start
      $0.review = DevCleanupReviewFeature.State(machines: machines)
    }
    #expect(
      store.state.review?.selected
        == [
          DevCleanupItemID(machine: "this-mac", path: "/wt/a/node_modules"),
          DevCleanupItemID(machine: Self.host.id.uuidString, path: "/Users/me/Library/Developer/Xcode/DerivedData/X"),
        ])
    #expect(received.value.count == 2)
  }

  @Test func aMergeScanWithLittleToFreeStaysQuiet() async {
    var client = DevCleanupClient.testValue
    client.scan = { _ in [Self.candidate(.mergedWorktreeBuildOutput, "/wt/a/node_modules", kilobytes: 10)] }
    let store = Self.makeStore(client: client)
    await store.send(.scan(.merge, DevCleanupInputs(localRoots: ["/repo"]))) { $0.isScanning = true }
    await store.receive(\.scanFinished) { $0.isScanning = false }
  }

  @Test func aSecondMergeSoonAfterAnOfferIsNotOfferedAgain() async {
    var state = DevCleanupFeature.State()
    state.lastOfferedAt = Self.start.addingTimeInterval(-60)
    let store = Self.makeStore(state)
    await store.send(.scan(.merge, DevCleanupInputs(localRoots: ["/repo"])))
  }

  @Test func scanNowAlwaysScansAndSaysWhenThereIsNothing() async {
    var state = DevCleanupFeature.State()
    state.$isEnabled.withLock { $0 = false }
    state.lastOfferedAt = Self.start
    let store = Self.makeStore(state)
    await store.send(.scanNowTapped)
    await store.receive(\.delegate.requestScan, .manual)
    await store.send(.scan(.manual, DevCleanupInputs(localRoots: ["/repo"]))) { $0.isScanning = true }
    await store.receive(\.scanFinished) {
      $0.isScanning = false
      $0.lastMessage = "Nothing to clean up."
    }
  }
}

@MainActor
struct DevCleanupReviewFeatureTests {
  private static let host = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!, name: "Mini", username: "me", address: "mini")

  private static let machines = [
    DevCleanupMachineScan(
      target: .thisMac(repositoryRoots: ["/repo"], mergedWorktrees: []),
      candidates: [
        .init(category: .mergedWorktreeBuildOutput, kilobytes: 2048, path: "/wt/a/node_modules", detail: "feat/a"),
        .init(category: .mergedWorktreeBuildOutput, kilobytes: 1024, path: "/wt/a/.build", detail: "feat/a"),
        .init(category: .packageCaches, kilobytes: 4096, path: "/Users/me/.npm/_cacache", detail: ""),
      ]
    ),
    DevCleanupMachineScan(
      target: .host(host, repositoryRoots: ["/r"]),
      candidates: [.init(category: .xcodeDerivedData, kilobytes: 512, path: "/dd/X", detail: "/gone")]
    ),
  ]

  @Test func groupsToggleTogetherAndTheTotalFollows() async {
    let store = TestStore(initialState: DevCleanupReviewFeature.State(machines: Self.machines)) {
      DevCleanupReviewFeature()
    }
    #expect(store.state.selectedKilobytes == 2048 + 1024 + 512)
    await store.send(.toggleGroup(machine: "this-mac", category: .packageCaches)) {
      $0.selected.insert(DevCleanupItemID(machine: "this-mac", path: "/Users/me/.npm/_cacache"))
    }
    await store.send(.toggleGroup(machine: "this-mac", category: .mergedWorktreeBuildOutput)) {
      $0.selected.remove(DevCleanupItemID(machine: "this-mac", path: "/wt/a/node_modules"))
      $0.selected.remove(DevCleanupItemID(machine: "this-mac", path: "/wt/a/.build"))
    }
    await store.send(.toggleItem(DevCleanupItemID(machine: "this-mac", path: "/wt/a/.build"))) {
      $0.selected.insert(DevCleanupItemID(machine: "this-mac", path: "/wt/a/.build"))
    }
  }

  @Test func deletingSendsEachMachineOnlyItsSelectedPathsAndReportsWhatWasFreed() async {
    let calls = LockIsolated<[String: [String]]>([:])
    var client = DevCleanupClient.testValue
    client.delete = { target, paths in
      calls.withValue { $0[target.id] = paths }
      switch target {
      case .thisMac: return .init(deleted: ["/wt/a/node_modules"], skipped: ["/wt/a/.build"])
      case .host: return .init(deleted: ["/dd/X"])
      }
    }
    let store = TestStore(initialState: DevCleanupReviewFeature.State(machines: Self.machines)) {
      DevCleanupReviewFeature()
    } withDependencies: {
      $0.devCleanupClient = client
    }

    await store.send(.deleteTapped) { $0.phase = .deleting }
    await store.receive(\.deleteFinished) {
      $0.phase = .finished(
        freedKilobytes: 2048 + 512,
        problems: ["/wt/a/.build was not deleted: it no longer looks safe to delete."]
      )
    }
    #expect(calls.value == ["this-mac": ["/wt/a/.build", "/wt/a/node_modules"], Self.host.id.uuidString: ["/dd/X"]])
  }
}
