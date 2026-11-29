import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

@MainActor
struct RemoteKageNotificationReadsExplorerTests {
  @Test(.dependencies) func aHostThatAppliesReadsIsAskedOnceAndTheReadNeverComesBack() {
    let result = RemoteKageReadExplorer(host: .appliesReads, cancelledFetchesCanAnswer: false).explore()
    #expect(result.violation == nil, "\(result.violation?.description ?? "")")
    #expect(result.reachedAcknowledgedRead)
    #expect(result.statesExplored > 1_000)
  }

  @Test(.dependencies) func aHostThatAcknowledgesWithoutApplyingIsStillAskedOnlyOnce() {
    let result = RemoteKageReadExplorer(host: .acknowledgesWithoutApplying, cancelledFetchesCanAnswer: false).explore()
    #expect(result.violation == nil, "\(result.violation?.description ?? "")")
    #expect(result.reachedAcknowledgedRead)
  }

  @Test(.dependencies) func theGuaranteesRestOnACancelledFetchNeverAnswering() {
    let result = RemoteKageReadExplorer(host: .appliesReads, cancelledFetchesCanAnswer: true).explore()
    let assumption = "TCA drops a cancelled effect's send; if a cancelled fetch could still answer, this is what breaks"
    withKnownIssue(Comment(rawValue: assumption)) {
      if let violation = result.violation { Issue.record("\(violation)") }
    }
  }

  @Test(.dependencies) func aFetchStartedBeforeAnAcknowledgedReadIsCancelledNotApplied() async {
    let clock = TestClock()
    let calls = LockIsolated(0)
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
        try await clock.sleep(for: .seconds(call == 1 ? 60 : 1))
        return RemoteKageReadExplorer.snapshot(unread: call == 1)
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    let selection = RemoteKagePollingFixtures.selection

    await store.send(.pollTick)
    await store.send(.notificationsRead(selection, notificationID: "n1"))
    await store.receive(\.notificationSyncSucceeded)
    await clock.advance(by: .seconds(1))
    await store.receive(\.snapshotResponse)
    await clock.advance(by: .seconds(60))
    await store.skipReceivedActions(strict: false)

    #expect(calls.value == 2)
    #expect(store.state.notifications(for: selection)?.map(\.id) == [])
    #expect(store.state.unreadNotificationCount(for: selection) == 0)
    await store.skipInFlightEffects(strict: false)
  }
}

@MainActor
struct RemoteKageReadExplorer {
  enum HostBehaviour: String {
    case appliesReads
    case acknowledgesWithoutApplying
  }

  struct Bounds {
    var fetches = 4
    var shows = 3
    var clicks = 1
  }

  struct Violation: CustomStringConvertible {
    let rule: String
    let trace: [String]
    var description: String {
      "\(rule) broken after:\n" + trace.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }
  }

  struct Result {
    var violation: Violation?
    var statesExplored = 0
    var reachedAcknowledgedRead = false
  }

  private struct Fetch: Hashable {
    let generation: Int
    var servedUnread: Bool?
    var supersededBy: Int?
  }

  private struct Command: Hashable {
    let requestID: Int
    let fromShow: Bool
    var taken = false
  }

  private struct World {
    var feature: RemoteKageFeature.State
    var hostUnread = true
    var fetches: [Fetch] = []
    var commands: [Command] = []
    var knownGeneration = 0
    var knownRequestID = 0
    var fetchesStarted = 0
    var shows = 0
    var clicks = 0
    var askedOnShow = 0
    var acknowledged = false
    var trace: [String] = []
  }

  private typealias Fixtures = RemoteKagePollingFixtures
  nonisolated private static let notificationID = "n1"
  nonisolated private static let tabID = "t1"
  static let now = Date(timeIntervalSince1970: 1_000_000)

  let host: HostBehaviour
  let cancelledFetchesCanAnswer: Bool
  var bounds = Bounds()

  func explore() -> Result {
    var result = Result()
    var visited: Set<String> = []
    var queue = [initialWorld()]
    var head = 0
    while head < queue.count {
      let world = queue[head]
      head += 1
      guard visited.insert(key(world)).inserted else { continue }
      result.statesExplored += 1
      if world.acknowledged { result.reachedAcknowledgedRead = true }
      if let rule = brokenRule(world) {
        result.violation = Violation(rule: rule, trace: world.trace)
        return result
      }
      queue.append(contentsOf: successors(world))
    }
    return result
  }

  static func onlineState() -> RemoteKageFeature.State {
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
      status: .online, lastSnapshot: Self.snapshot(unread: true), lastUpdated: Self.now)
    return state
  }

  private func initialWorld() -> World {
    World(feature: Self.onlineState())
  }

  nonisolated static func snapshot(unread: Bool) -> HostSnapshot {
    var snapshot = Fixtures.snapshot(tabs: [Fixtures.tab(tabID)])
    snapshot.repositories[0].worktrees[0].notifications =
      unread
      ? [
        HostSnapshot.Notification(
          id: notificationID, tabID: tabID, title: "Done", body: "", createdAt: 1, isRead: false)
      ]
      : []
    snapshot.repositories[0].worktrees[0].unreadNotificationCount = unread ? 1 : 0
    return snapshot
  }

  private func brokenRule(_ world: World) -> String? {
    if world.askedOnShow > 1 {
      return "R1 (showing the tab asked the host to read \(Self.notificationID) \(world.askedOnShow) times)"
    }
    guard host == .appliesReads, world.acknowledged else { return nil }
    let selection = Fixtures.selection
    let visible = world.feature.notifications(for: selection)?.contains { $0.id == Self.notificationID } == true
    let counted = (world.feature.unreadNotificationCount(for: selection) ?? 0) > 0
    if visible || counted {
      return "R2 (\(Self.notificationID) shows unread again after the host acknowledged reading it)"
    }
    return nil
  }

  private func successors(_ world: World) -> [World] {
    var next: [World] = []
    let hostID = Fixtures.hostID
    let selection = Fixtures.selection
    if world.fetchesStarted < bounds.fetches {
      next.append(send(.pollTick, to: world, "the poll timer fires"))
    }
    if world.shows < bounds.shows {
      var shown = send(.remoteTabShown(selection, tabID: Self.tabID), to: world, "the tab is on screen", fromShow: true)
      shown.shows += 1
      next.append(shown)
    }
    if world.clicks < bounds.clicks {
      var clicked = send(
        .notificationsRead(selection, notificationID: Self.notificationID), to: world, "the user clicks Mark as Read")
      clicked.clicks += 1
      next.append(clicked)
    }
    for (index, fetch) in world.fetches.enumerated() {
      let cancelled = isCancelled(fetch, in: world)
      let canAnswer = !cancelled || cancelledFetchesCanAnswer
      let late =
        cancelled ? " after it was cancelled" : fetch.supersededBy.map { " while fetch \($0) is starting" } ?? ""
      if fetch.servedUnread == nil, canAnswer {
        var served = world
        served.fetches[index].servedUnread = world.hostUnread
        served.trace.append(
          "the host builds the snapshot for fetch \(fetch.generation) (\(world.hostUnread ? "n1 unread" : "n1 read"))")
        next.append(served)
      }
      if let unread = fetch.servedUnread, canAnswer {
        var delivered = world
        delivered.fetches.remove(at: index)
        next.append(
          send(
            .snapshotResponse(hostID, .success(Self.snapshot(unread: unread)), generation: fetch.generation),
            to: delivered, "the reply to fetch \(fetch.generation) arrives\(late)"))
      }
      if !cancelled {
        var failed = world
        failed.fetches.remove(at: index)
        next.append(
          send(
            .snapshotResponse(hostID, .failure(.unreachable("down")), generation: fetch.generation),
            to: failed, "fetch \(fetch.generation) fails"))
      }
    }
    for (index, command) in world.commands.enumerated() {
      if !command.taken {
        var taken = world
        taken.commands[index].taken = true
        if host == .appliesReads {
          taken.hostUnread = false
          taken.trace.append("the host marks n1 read for request \(command.requestID)")
        } else {
          taken.trace.append("the host takes request \(command.requestID) but leaves n1 unread")
        }
        next.append(taken)
      } else {
        var acknowledged = world
        acknowledged.commands.remove(at: index)
        acknowledged.acknowledged = true
        next.append(
          send(
            .notificationSyncSucceeded(hostID, requestID: command.requestID), to: acknowledged,
            "the host's yes for request \(command.requestID) arrives"))
      }
      var failed = world
      failed.commands.remove(at: index)
      next.append(
        send(
          .notificationSyncFailed(hostID, requestID: command.requestID, .unreachable("timeout")), to: failed,
          "request \(command.requestID) fails\(command.taken ? " after the host took it" : "")"))
    }
    return next
  }

  private func send(
    _ action: RemoteKageFeature.Action, to world: World, _ step: String, fromShow: Bool = false
  ) -> World {
    var world = world
    world.trace.append(step)
    withDependencies {
      $0.date = .constant(Self.now)
    } operation: {
      _ = RemoteKageFeature().reduce(into: &world.feature, action: action)
    }
    let generation = world.feature.fetchGenerations[Fixtures.hostID] ?? 0
    while world.knownGeneration < generation {
      world.knownGeneration += 1
      for index in world.fetches.indices where world.fetches[index].supersededBy == nil {
        world.fetches[index].supersededBy = world.knownGeneration
      }
      world.fetches.append(Fetch(generation: world.knownGeneration))
      world.fetchesStarted += 1
    }
    let entries = world.feature.notificationReads[Fixtures.hostID]?.entries ?? []
    for entry in entries where entry.id > world.knownRequestID {
      world.commands.append(Command(requestID: entry.id, fromShow: fromShow))
      if fromShow { world.askedOnShow += 1 }
    }
    world.knownRequestID = max(world.knownRequestID, entries.map(\.id).max() ?? 0)
    return world
  }

  private func isCancelled(_ fetch: Fetch, in world: World) -> Bool {
    guard let newer = fetch.supersededBy else { return false }
    guard let successor = world.fetches.first(where: { $0.generation == newer }) else { return true }
    return successor.servedUnread != nil || isCancelled(successor, in: world)
  }

  private func key(_ world: World) -> String {
    let feature = world.feature
    let hostID = Fixtures.hostID
    let hostState = feature.hostStates[hostID]
    return [
      "\(world.hostUnread)", "\(world.fetches)", "\(world.commands)", "\(world.knownGeneration)",
      "\(world.knownRequestID)", "\(world.fetchesStarted)", "\(world.shows)", "\(world.clicks)",
      "\(world.askedOnShow)", "\(world.acknowledged)",
      "\(feature.notificationReads)", "\(feature.shownReadRequests)", "\(feature.fetchGenerations)",
      "\(feature.snapshotsInFlight)", "\(feature.pollSchedules)",
      "\(hostState?.lastSnapshot?.unreadNotificationIDs.sorted() ?? [])", "\(String(describing: hostState?.status))",
    ].joined(separator: "|")
  }
}
