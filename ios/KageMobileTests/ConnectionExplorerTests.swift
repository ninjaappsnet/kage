import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ConnectionExplorerTests {
  @Test(.timeLimit(.minutes(15)))
  func everyOrderOfEventsOnTheRealReducerKeepsTheConnectionsPromises() async throws {
    let explorer = ConnectionExplorer()
    try await explorer.explore()
    #expect(explorer.worlds >= 400)
    #expect(explorer.steps >= 10_000)
    #expect(explorer.lateActions >= 10_000)
    #expect(explorer.reached.isSuperset(of: ConnectionWorld.Landmark.allCases))
  }
}

struct ConnectionWorld: Hashable {
  enum Landmark: CaseIterable {
    case live
    case lastScreenWhileWaiting
    case oldScreenUnderANewWatch
    case sessionEnded
    case channelFailed
    case closingWhileWanted
    case openedAfterLeaving
    case stoppedByIdentity
    case stoppedByRefusal
    case stoppedByKey
    case retryDueWhileClosing
    case forgottenWhileClosing
    case keptWhileTheAnswerIsLate
    case tabLeftWhileItsOutputIsOnTheWay
  }

  var isOnScreen: Bool
  var isAllowed = true
  var isForgotten = false
  var isRunning = true
  var isTabOpen = false
  var phase: MacConnectionFeature.Phase
  var isRetryDue = false
  var stage: ScriptedMac.Stage?
  var isToldToClose: Bool
  var asks = 0
  var beatsSinceAsked = 0
  var quietBeats = 0
  var hasUnheardArrivals = false
  var isOutputOnTheWay = false
  var beatsOfSilence = 0
  var channels = 0
  var over: MacConnectionFeature.WatchOver.Reason?
  var isOverBeforeTheLastAsk = false
  var shownFrames = 0
  var screenIsCurrent = false

  var landmarks: [Landmark] {
    let hasScreen = shownFrames > 0
    let reached: [(Landmark, Bool)] = [
      (.live, screenIsCurrent),
      (.lastScreenWhileWaiting, phase == .waiting && hasScreen),
      (.oldScreenUnderANewWatch, channels > 0 && hasScreen && !screenIsCurrent),
      (.sessionEnded, over == .sessionEnded),
      (.channelFailed, over == .channelFailed),
      (.closingWhileWanted, isOnScreen && isAllowed && phase == .idle && isToldToClose),
      (.openedAfterLeaving, !isOnScreen && stage == .open),
      (.retryDueWhileClosing, isRetryDue && isToldToClose),
      (.forgottenWhileClosing, isForgotten && stage == .open),
      (.keptWhileTheAnswerIsLate, asks > 0 && beatsSinceAsked == 2),
      (.tabLeftWhileItsOutputIsOnTheWay, isOutputOnTheWay && !isTabOpen && asks > 0 && quietBeats > 0),
      (.stoppedByIdentity, phase == .stopped(.hostIdentityChanged)),
      (.stoppedByRefusal, phase == .stopped(.notAccepted)),
      (.stoppedByKey, phase == .stopped(.keyUnusable)),
    ]
    return reached.filter(\.1).map(\.0)
  }
}

@MainActor
final class ExploredPhone {
  enum Event: Hashable {
    case forget
    case pairAgain
    case leave
    case comeBack
    case forbid
    case allow
    case tryAgain
    case openTab
    case openOtherTab
    case goBack
    case keyGiven
    case keyUnusable
    case opens
    case unreachable
    case refused
    case identityChanged
    case linkEnds
    case snapshot(sessionsRun: Bool)
    case snapshotUnreadable
    case snapshotFails
    case pieceOfAnAnswer
    case outputOfTheTabLeft
    case screen
    case output
    case sessionEnds
    case channelFails
    case timePasses
  }

  private struct Over {
    var reason: MacConnectionFeature.WatchOver.Reason
    var asked: Int
  }

  private static let mostFramesShown = 2
  private static let beatsOfSilenceAllowed = 2
  private static let untilTheNextBeat: Duration = .seconds(5)
  private static let longerThanAnyRetry: Duration = .seconds(30)

  private let phone = PhoneWithMac(holdsKeys: true)
  private var isOnScreen = false
  private var isAllowed = true
  private var isForgotten = false
  private var isStopped = false
  private var isRunning = true
  private var viewed = MacConnectionFeature.Viewed.projects
  private var over: Over?
  private var shown: [SessionFrame] = []
  private var screenFrom: Int?
  private var isWatched = false
  private var beatsOfSilence = 0
  private var position = 0

  nonisolated deinit {}

  private var mac: ScriptedMac { phone.mac }
  private var mayConnect: Bool { isOnScreen && isAllowed && !isForgotten && !isStopped }
  private var isConnected: Bool { mac.stage == .open && !mac.isToldToClose }

  var world: ConnectionWorld {
    let state = phone.state
    guard !isForgotten else {
      return ConnectionWorld(
        isOnScreen: isOnScreen, isForgotten: true, phase: state.phase, stage: mac.stage,
        isToldToClose: mac.stage != nil && mac.isToldToClose)
    }
    return ConnectionWorld(
      isOnScreen: isOnScreen, isAllowed: isAllowed, isForgotten: isForgotten, isRunning: isRunning,
      isTabOpen: viewed != .projects,
      phase: state.phase, isRetryDue: state.isRetryDue, stage: mac.stage,
      isToldToClose: mac.stage != nil && mac.isToldToClose, asks: mac.asksInFlight,
      beatsSinceAsked: isConnected ? state.pulse.beatsSinceAsked : 0,
      quietBeats: isWaitingForAnAnswer && !mac.hasUnheardArrivals ? state.pulse.quietBeats : 0,
      hasUnheardArrivals: isWaitingForAnAnswer && mac.hasUnheardArrivals,
      isOutputOnTheWay: isConnected && mac.isOutputOnTheWay,
      beatsOfSilence: isWaitingForAnAnswer ? beatsOfSilence : 0, channels: mac.channels.count,
      over: over?.reason, isOverBeforeTheLastAsk: over.map { $0.asked < mac.asked } ?? false,
      shownFrames: min(shown.count, isLive ? Self.mostFramesShown : 1),
      screenIsCurrent: isLive)
  }

  private var isLive: Bool { screenFrom != nil && mac.channels.last?.number == screenFrom }

  private var isWaitingForAnAnswer: Bool { isConnected && mac.asksInFlight > 0 }

  var events: [Event] {
    var events: [Event] = [.timePasses, isOnScreen ? .leave : .comeBack]
    if !isForgotten {
      events += [.forget, .pairAgain, isAllowed ? .forbid : .allow]
      events += viewed == .projects ? [.openTab] : [.openOtherTab, .goBack]
    }
    if isStopped { events.append(.tryAgain) }
    switch mac.stage {
    case nil: break
    case .key: events += [.keyGiven, .keyUnusable]
    case .opening: events += [.opens, .unreachable, .refused, .identityChanged]
    case .open: events.append(.linkEnds)
    }
    if mac.stage == .opening, mac.isToldToClose { events.append(.linkEnds) }
    if mac.asksInFlight > 0 {
      events += [.snapshot(sessionsRun: true), .snapshot(sessionsRun: false), .snapshotUnreadable, .snapshotFails]
      events.append(.pieceOfAnAnswer)
    }
    if isConnected, mac.isOutputOnTheWay { events.append(.outputOfTheTabLeft) }
    if let channel = mac.channels.last {
      events += [.screen, .sessionEnds, .channelFails]
      if channel.sent > 0, shown.count < Self.mostFramesShown { events.append(.output) }
    }
    return events
  }

  func take(_ event: Event) async -> String? {
    let before = world
    let attempts = mac.attempts
    let asked = mac.asked
    let wasWaitingForAnAnswer = isWaitingForAnAnswer
    let isTooSilent = beatsOfSilence == Self.beatsOfSilenceAllowed
    await perform(event)
    if event == .timePasses, wasWaitingForAnAnswer, isConnected == isTooSilent {
      return isTooSilent
        ? "GivenUpInTime: waits longer for a silent Mac" : "GivesUpOnlyInSilence: drops a Mac that still sends"
    }
    listen(to: event, hasAsked: mac.asked != asked)
    if !isConnected, over?.reason == .channelFailed { over = nil }
    isWatched = isConnected && viewed != .projects && over == nil && (isRunning || isWatched)
    if !mayConnect, mac.attempts != attempts { return "OnlyWhileAllowed: connects while it may not" }
    if before.phase == .waiting, before.stage == nil, event == .timePasses, mac.attempts == attempts {
      return "a retry never comes"
    }
    return brokenPromise
  }

  private func listen(to event: Event, hasAsked: Bool) {
    switch event {
    case _ where hasAsked: beatsOfSilence = 1
    case .timePasses: beatsOfSilence += 1
    case .pieceOfAnAnswer, .outputOfTheTabLeft, .screen, .output, .sessionEnds: beatsOfSilence = 0
    default: break
    }
  }

  private func perform(_ event: Event) async {
    switch event {
    case .forget:
      (isForgotten, isStopped) = (true, false)
      await phone.send(.forgotten)
    case .pairAgain:
      isStopped = false
      await phone.send(.pairedAgain(phone.state.mac))
    case .leave, .comeBack:
      isOnScreen = event == .comeBack
      await phone.send(.onScreenChanged(isOnScreen))
    case .forbid, .allow:
      isAllowed = event == .allow
      await phone.send(.allowedChanged(isAllowed))
    case .tryAgain:
      isStopped = false
      await phone.send(.tryAgainTapped)
    case .openTab: await view(.tab(MacSnapshot.firstTab))
    case .openOtherTab:
      let isFirst = viewed == .tab(MacSnapshot.firstTab)
      await view(.tab(isFirst ? MacSnapshot.secondTab : MacSnapshot.firstTab))
    case .goBack: await view(.projects)
    case .timePasses: await phone.wait(isConnected ? Self.untilTheNextBeat : Self.longerThanAnyRetry)
    default: await open(event)
    }
  }

  private func open(_ event: Event) async {
    let wasTold = mac.isToldToClose
    switch event {
    case .keyGiven: await phone.theMac { $0.giveKey() }
    case .keyUnusable:
      isStopped = !wasTold
      await phone.theMac { $0.refuseKey() }
    case .opens: await phone.theMac { $0.accept() }
    case .unreachable: await phone.theMac { $0.refuse(KageSSHError.unreachable) }
    case .refused, .identityChanged:
      isStopped = !wasTold
      let error = event == .refused ? KageSSHError.notAccepted : .hostIdentityChanged
      await phone.theMac { $0.refuse(error) }
    case .linkEnds: await phone.theMac { $0.end() }
    default: await answer(event)
    }
  }

  private func view(_ newlyViewed: MacConnectionFeature.Viewed) async {
    (viewed, shown, screenFrom, over, isWatched) = (newlyViewed, [], nil, nil, false)
    await phone.send(.viewed(newlyViewed))
  }

  private func answer(_ event: Event) async {
    switch event {
    case .snapshot(let sessionsRun):
      isRunning = sessionsRun
      if sessionsRun, let ended = over, ended.asked < mac.asked { over = nil }
      let snapshot = MacSnapshot.studio(firstRuns: sessionsRun, secondRuns: sessionsRun)
      await phone.theMac { $0.answer(.success(snapshot.answer)) }
    case .snapshotUnreadable:
      await phone.theMac { $0.answer(.success(KageSSHOutput(exitStatus: 69, output: Data()))) }
    case .snapshotFails: await phone.theMac { $0.answer(.failure(KageSSHError.noAnswer)) }
    case .pieceOfAnAnswer: await phone.theMac { $0.sendPieceOfAnAnswer() }
    case .outputOfTheTabLeft: await phone.theMac { $0.sendTheOutputOfTheTabLeft() }
    case .screen:
      screenFrom = mac.channels.last?.number
      shown = [.screen(nextPosition())]
      await phone.theMac { $0.send(shown[0]) }
    case .output:
      let frame = SessionFrame.output(nextPosition())
      shown.append(frame)
      await phone.theMac { $0.send(frame) }
    case .sessionEnds:
      shown.append(.ended)
      over = Over(reason: .sessionEnded, asked: mac.asked)
      await phone.theMac { $0.send(.ended) }
    case .channelFails:
      over = Over(reason: .channelFailed, asked: mac.asked)
      await phone.theMac { $0.failChannel() }
    default: break
    }
  }

  private func nextPosition() -> String {
    position += 1
    return "channel \(mac.channels.last?.number ?? 0), frame \(position)"
  }

  private var brokenPromise: String? {
    let state = phone.state
    if let problem = mac.problems.first { return "AtMostOneConnection: \(problem)" }
    if !mayConnect, mac.stage == .opening || mac.stage == .open, !mac.isToldToClose {
      return "ClosesAfterLeaving: the connection stays open"
    }
    if mayConnect, mac.stage == nil, state.phase != .waiting { return "nothing tries to connect" }
    if isStopped != (ConnectionStatus(state)?.isStopped == true) {
      return "NeverAfterStop: a stop isn't said, or is over"
    }
    if phone.shown != shown { return "ScreenInOrder: shows \(phone.shown), not \(shown)" }
    return brokenWatch ?? brokenAsks
  }

  private var brokenWatch: String? {
    guard case .tab(let tab) = viewed else { return mac.channels.isEmpty ? nil : "a tab is watched that isn't shown" }
    let sessions = isWatched ? [MacSnapshot.session(tab)] : []
    if mac.channels.map(\.session) != sessions { return "watches \(mac.channels.map(\.session)), not \(sessions)" }
    let content = SessionContent(phone.state)
    if content.isLive != isLive { return "says the screen is \(isLive ? "not " : "")live" }
    return (content.notice == nil) == isLive ? nil : "doesn't say why the screen isn't live"
  }

  private var brokenAsks: String? {
    mac.asksInFlight > 0 && !isConnected ? "a snapshot is in flight without a connection" : nil
  }

  func lateActions() -> [MacConnectionFeature.Action] {
    let state = phone.state
    let before = state.generation - 1
    let over = state.phase == .connected || state.phase == .connecting ? [before] : [before, state.generation]
    let other = MacConnectionFeature.SnapshotAnswer.snapshot(.studio(name: "Late"))
    var actions: [MacConnectionFeature.Action] = over.flatMap { generation -> [MacConnectionFeature.Action] in
      [
        .opened(.init(generation: generation, link: Self.lateLink)), .beat(generation, hasHeard: true),
        .beat(generation, hasHeard: false),
        .snapshotAnswered(generation, .success(other)),
        .snapshotAnswered(generation, .failure(KageSSHError.closed)),
      ]
    }
    actions += [.notOpened(before, KageSSHError.notAccepted), .closed(before), .retryDue(before)]
    if state.phase != .waiting { actions.append(.retryDue(state.generation)) }
    let last = state.watchesStarted
    var watches = [(before, last), (before, last - 1), (state.generation, last - 1)]
    if state.watch == nil { watches.append((state.generation, last)) }
    for (generation, number) in watches {
      let watch = MacConnectionFeature.Watch(generation: generation, number: number)
      actions += [
        .frame(.init(watch: watch, frame: .screen("late"))), .frame(.init(watch: watch, frame: .output("late"))),
        .frame(.init(watch: watch, frame: .ended)), .watchFailed(watch),
      ]
    }
    return actions
  }

  func takeLate(_ actions: [MacConnectionFeature.Action]) async -> String? {
    let (state, shown, calls) = (phone.state, phone.shown, mac.calls)
    for action in actions {
      phone.store.send(action)
      if phone.state != state || phone.shown != shown { return "a late \(action) changes something" }
    }
    await phone.settle()
    return phone.state == state && mac.calls == calls ? nil : "a late action has an effect"
  }

  private static let lateLink = MacLink(
    run: { _ in throw KageSSHError.closed }, watch: { _ in AsyncThrowingStream { $0.finish() } }, close: {},
    closed: {}, files: { ScriptedFiles.none }, arrivals: { 0 })
}

@MainActor
final class ConnectionExplorer {
  struct Problem: Error, CustomStringConvertible {
    var promise: String
    var events: [ExploredPhone.Event]
    var walked: [ExploredPhone.Event]

    var description: String {
      "\(promise) after \(events.map { "\($0)" }); the walk ended \(walked.suffix(12).map { "\($0)" })"
    }
  }

  private struct Node {
    var untried: [ExploredPhone.Event]
    var edges: [(event: ExploredPhone.Event, world: Int)] = []
  }

  private(set) var steps = 0
  private(set) var lateActions = 0
  private(set) var reached: Set<ConnectionWorld.Landmark> = []
  private var nodes: [Node] = []
  private var index: [ConnectionWorld: Int] = [:]
  private var phone = ExploredPhone()
  private var current = 0
  private var walked: [ExploredPhone.Event] = []

  nonisolated deinit {}

  var worlds: Int { nodes.count }

  func explore() async throws {
    try await arrive(by: nil)
    while true {
      if let event = nodes[current].untried.popLast() {
        try await take(event)
      } else if let path = path(from: current, to: { !self.nodes[$0].untried.isEmpty }) {
        try await walk(path)
      } else if let path = path(from: 0, to: { !self.nodes[$0].untried.isEmpty }) {
        phone = ExploredPhone()
        current = 0
        walked = []
        try await walk(path)
      } else {
        return
      }
    }
  }

  private func take(_ event: ExploredPhone.Event) async throws {
    steps += 1
    walked.append(event)
    if let promise = await phone.take(event) { throw problem(promise, event) }
    try await arrive(by: event)
  }

  private func arrive(by event: ExploredPhone.Event?) async throws {
    let world = phone.world
    let from = current
    if let known = index[world] {
      current = known
    } else {
      current = nodes.count
      index[world] = current
      nodes.append(Node(untried: phone.events))
      reached.formUnion(world.landmarks)
      let late = phone.lateActions()
      lateActions += late.count
      if let promise = await phone.takeLate(late) { throw problem(promise, event, at: from) }
    }
    if let event { nodes[from].edges.append((event, current)) }
  }

  private func walk(_ path: [(event: ExploredPhone.Event, world: Int)]) async throws {
    for (event, world) in path {
      steps += 1
      walked.append(event)
      if let promise = await phone.take(event) { throw problem(promise, event) }
      guard index[phone.world] == world else { throw problem("the same events lead elsewhere", event) }
      current = world
    }
  }

  private func problem(_ promise: String, _ event: ExploredPhone.Event?, at node: Int? = nil) -> Problem {
    let node = node ?? current
    let path = path(from: 0, to: { $0 == node }) ?? []
    return Problem(promise: promise, events: path.map(\.event) + [event].compactMap(\.self), walked: walked)
  }

  private func path(
    from start: Int, to isGoal: (Int) -> Bool
  ) -> [(event: ExploredPhone.Event, world: Int)]? {
    var cameFrom: [Int: (node: Int, event: ExploredPhone.Event)] = [:]
    var queue = [start]
    var head = 0
    while head < queue.count {
      let node = queue[head]
      head += 1
      if isGoal(node) {
        var path: [(event: ExploredPhone.Event, world: Int)] = []
        var last = node
        while last != start, let (previous, event) = cameFrom[last] {
          path.append((event, last))
          last = previous
        }
        return path.reversed()
      }
      for (event, world) in nodes[node].edges where world != start && cameFrom[world] == nil {
        cameFrom[world] = (node, event)
        queue.append(world)
      }
    }
    return nil
  }
}
