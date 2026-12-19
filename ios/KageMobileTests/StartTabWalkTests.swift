import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct StartTabWalkTests {
  @Test(.timeLimit(.minutes(20)))
  func everyOrderOfEventsAroundAStartKeepsWhatIsShownTrueAndSendsOnlyWhatWasTapped() async throws {
    _ = try TypingPhone()
    let walk = EventWalk { ExploredStart() }
    try await walk.explore()
    #expect(walk.worlds.count >= 200)
    #expect(walk.steps >= 2_000)
    #expect(walk.lateActions >= 500)
    let missing = Set(StartWorld.Landmark.allCases).subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(missing == [], "never reached: \(missing)")
  }
}

struct StartWorld: Hashable {
  enum Landmark: CaseIterable {
    case askedWhileLocked
    case waitsForItsConnection
    case sentAndWaitingForAnswer
    case answeredWithAStaleSnapshotInFlight
    case answeredWhileAnotherTabIsOpen
    case failedBecauseTheTabDidNotStart
    case droppedWhileStarting
    case failedByTheMac
    case offeredAgainAfterAFailure
  }

  var isActive: Bool
  var shown: ExploredStart.Shown
  var isViewUp: Bool
  var macRuns: Bool
  var seen: Bool?
  var start: ExploredStart.Start?
  var lock: ExploredStart.Lock
  var waiting: Bool
  var running: Bool
  var hasStaleSnapshot: Bool
  var connection: ScriptedTyping.Stage?
  var connectionIsClosing: Bool
  var hasFailed: Bool
  var isAsking: Bool

  var landmarks: [Landmark] {
    var reached: [(Landmark, Bool)] = [
      (.askedWhileLocked, lock == .asking && start == .sending),
      (.waitsForItsConnection, waiting && lock == .open),
      (.sentAndWaitingForAnswer, running),
      (.answeredWithAStaleSnapshotInFlight, start == .answered && hasStaleSnapshot),
      (.answeredWhileAnotherTabIsOpen, start == .answered && shown != .first),
      (.droppedWhileStarting, start != nil && !isViewUp && isActive),
      (.offeredAgainAfterAFailure, hasFailed && start == nil && seen == false && isViewUp),
    ]
    if case .failed(let reason) = start {
      reached.append((.failedBecauseTheTabDidNotStart, reason == ExploredStart.didNotStart))
      reached.append((.failedByTheMac, reason == ExploredStart.refusal))
    }
    return reached.filter(\.1).map(\.0)
  }
}

/// The whole app on two scripted Macs, with a record of what a start of Studio's first tab should do.
@MainActor
final class ExploredStart: WalkedPhone {
  nonisolated static let didNotStart = "The tab didn't start on Studio."
  nonisolated static let refusal = "The Mac refused."
  private static let staleAnswer = UUID()

  enum Shown: Hashable, CaseIterable {
    case list
    case first
    case second
  }

  enum Lock: Hashable {
    case locked
    case asking
    case open
  }

  enum Start: Hashable {
    case sending
    case answered
    case failed(String?)
  }

  enum Answer: Hashable {
    case started
    case startedButNotRunning
    case refused
  }

  enum Event: Hashable {
    case comeBack
    case leave
    case show(Shown)
    case viewDrops
    case viewReturns
    case snapshot
    case beat
    case macStops
    case tap
    case idle
    case bio(Bool)
    case connectionOpens
    case lockTapped
    case connectionFails
    case connectionEnds
    case answer(Answer)
  }

  private let phone: TypingPhone
  private var isActive = false
  private var shown = Shown.list
  private var isViewUp = false
  private var macRuns = false
  private var seen: Bool?
  private var start: Start?
  private var lock = Lock.locked
  private var waiting = false
  private var running = false
  private var hasStaleSnapshot = false
  private var requestsSent = 0
  private var hasFailed = false
  private var knownActions: Set<TypingAction.ID> = []

  init() {
    guard let phone = try? TypingPhone() else { preconditionFailure("The list of Macs couldn't be made.") }
    self.phone = phone
  }

  nonisolated deinit {}

  private var typing: ScriptedTyping { phone.typing }
  private var truth: MacSnapshot { MacSnapshot.studio(firstRuns: macRuns) }

  var world: StartWorld {
    StartWorld(
      isActive: isActive, shown: shown, isViewUp: isViewUp, macRuns: macRuns, seen: seen, start: start, lock: lock,
      waiting: waiting, running: running, hasStaleSnapshot: hasStaleSnapshot, connection: typing.connection?.stage,
      connectionIsClosing: typing.connection?.isToldToClose == true, hasFailed: hasFailed,
      isAsking: phone.view(phone.studio).asksInFlight > 0)
  }

  var events: [Event] {
    guard isActive else { return [.comeBack] }
    var events: [Event] =
      [.leave] + (lock == .open ? [.idle, .lockTapped] : [])
      + [Shown.first, .second].filter { $0 != shown }.map(Event.show)
    if let phase = expectedContent?.phase, phase != .starting { events.append(.tap) }
    events += isViewUp ? [.viewDrops, .snapshot] : [.viewReturns]
    if isViewUp, phone.view(phone.studio).asksInFlight == 0 { events.append(.beat) }
    if macRuns { events.append(.macStops) }
    if phone.biometrics.isAsking { events += [.bio(true), .bio(false)] }
    switch typing.connection?.stage {
    case .opening: events += [.connectionOpens, .connectionFails]
    case .open: events.append(.connectionEnds)
    default: break
    }
    if typing.runsInFlight > 0 { events += [.answer(.started), .answer(.startedButNotRunning), .answer(.refused)] }
    return events
  }

  func take(_ event: Event) async -> String? {
    switch event {
    case .comeBack, .leave: await takeScene(event)
    case .show, .viewDrops, .viewReturns, .snapshot, .beat, .macStops: await takeView(event)
    case .tap, .idle, .lockTapped, .bio, .answer: await takeLock(event)
    case .connectionOpens, .connectionFails, .connectionEnds: await takeConnection(event)
    }
    noteActions()
    return brokenPromise
  }

  private func takeScene(_ event: Event) async {
    switch event {
    case .comeBack:
      (isActive, lock) = (true, .open)
      await phone.send(.scenePhaseChanged(.active))
      await phone.after { phone.biometrics.succeed() }
      await phone.viewReturns(studio: truth)
      await phone.connectViews(to: [phone.mini])
      isViewUp = true
      seen = macRuns
      delivered(isFresh: true)
    case .leave:
      isActive = false
      locks()
      (start, isViewUp, hasStaleSnapshot) = (nil, false, false)
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.background))
      for view in phone.views.values { await phone.after { view.end() } }
    default: break
    }
  }

  private func takeView(_ event: Event) async {
    switch event {
    case .show(let next):
      shown = next
      await phone.show(next == .list ? .list : next == .first ? .first : .second, live: false)
    case .viewDrops:
      (isViewUp, hasStaleSnapshot) = (false, false)
      await phone.after { phone.view(phone.studio).end() }
    case .viewReturns:
      await phone.viewReturns(studio: truth)
      isViewUp = true
      seen = macRuns
      delivered(isFresh: true)
    case .snapshot:
      let isStale = phone.view(phone.studio).asksInFlight > 0 && hasStaleSnapshot
      await phone.refresh(studio: truth)
      hasStaleSnapshot = false
      seen = macRuns
      delivered(isFresh: !isStale)
    case .beat: await phone.waitForConnections(.seconds(5))
    case .macStops: macRuns = false
    default: break
    }
  }

  private func takeLock(_ event: Event) async {
    switch event {
    case .tap: await tapStart()
    case .idle:
      locks()
      await phone.wait(TypingPhone.fiveMinutes)
    case .lockTapped:
      locks()
      await phone.type(.lockTapped)
    case .bio(let isGiven):
      if isGiven { lock = .open } else { locks() }
      await phone.after { isGiven ? phone.biometrics.succeed() : phone.biometrics.fail() }
      if isGiven { startsIfConnected() }
    case .answer(let answer): await answered(answer)
    default: break
    }
  }

  private func takeConnection(_ event: Event) async {
    switch event {
    case .connectionOpens:
      await phone.after { typing.accept() }
      startsIfConnected()
    case .connectionFails:
      if typing.isInUse { losesTheConnection() }
      await phone.after { typing.refuse(KageSSHError.unreachable) }
    case .connectionEnds:
      if typing.isInUse { losesTheConnection() }
      await phone.after { typing.end() }
    default: break
    }
  }

  private func tapStart() async {
    let isOffered = true
    if isOffered {
      start = .sending
      waiting = true
      if lock == .locked { lock = .asking }
    }
    await phone.tap(.startTapped(phone.firstTab))
    if isOffered { startsIfConnected() }
  }

  private func startsIfConnected() {
    guard waiting, lock == .open, let connection = typing.connection, connection.stage == .open,
      !connection.isToldToClose
    else { return }
    (waiting, running) = (false, true)
    requestsSent += 1
  }

  private func answered(_ answer: Answer) async {
    let isStale = isViewUp && phone.view(phone.studio).asksInFlight > 0
    let wasRunning = running
    running = false
    if wasRunning, start == .sending {
      switch answer {
      case .started, .startedButNotRunning: start = .answered
      case .refused:
        start = .failed(Self.refusal)
        hasFailed = true
      }
      hasStaleSnapshot = isStale
    }
    if answer == .started { macRuns = true }
    let result: KageSSHOutput = answer == .refused ? .failed(Self.refusal) : .carriedOut
    await phone.after { typing.answerRun(.success(result)) }
  }

  private func locks() {
    losesTheConnection()
    lock = .locked
  }

  private func losesTheConnection() {
    if waiting || running, start == .sending {
      start = .failed(nil)
      hasFailed = true
    }
    (waiting, running) = (false, false)
  }

  private func delivered(isFresh: Bool) {
    switch start {
    case .answered where isFresh:
      if seen == true {
        start = nil
      } else {
        start = .failed(Self.didNotStart)
        hasFailed = true
      }
    case .failed where seen == true: start = nil
    default: break
    }
  }

  private func noteActions() {
    knownActions.formUnion(phone.state.projects.tabs.pending.keys)
  }

  private var expectedContent: TabStartContent? {
    guard isActive, isViewUp, seen == false else { return nil }
    switch start {
    case nil: return TabStartContent(macName: "Studio", phase: .offered)
    case .sending, .answered: return TabStartContent(macName: "Studio", phase: .starting)
    case .failed(let reason): return TabStartContent(macName: "Studio", phase: .failed(reason ?? ""))
    }
  }

  private var shownContent: TabStartContent? {
    let content = phone.startContent()
    guard case .failed = content?.phase, case .failed(nil)? = start else { return content }
    return TabStartContent(macName: content?.macName ?? "", phase: .failed(""))
  }

  private var brokenPromise: String? {
    if let problem = phone.problems.first { return problem }
    if shownContent != expectedContent {
      return "ShownIsTrue: shows \(String(describing: shownContent)), not \(String(describing: expectedContent))"
    }
    if case .failed(nil)? = start, case .failed(let reason)? = phone.startContent()?.phase, reason.isEmpty {
      return "FailureHasAReason: a failed start shows no reason"
    }
    if phone.requests.count != requestsSent || phone.requests.contains(where: { $0 != StartTabTests.startRequest }) {
      return "OnlyWhatWasTapped: sent \(phone.requests.count) requests, \(requestsSent) were due"
    }
    if isActive, phone.biometrics.isAsking != (lock == .asking) {
      return "OnePromptAtATime: a prompt is \(phone.biometrics.isAsking ? "" : "not ")on screen"
    }
    let pending = phone.state.projects.tabs.pending.count
    if pending != (waiting || running ? 1 : 0) { return "NothingForgotten: \(pending) tab actions pending" }
    return nil
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    let before = (phone.startContent(), phone.requests, phone.state.projects.tabs)
    let current = Set(phone.state.projects.tabs.pending.keys)
    let stale = knownActions.subtracting(current).sorted { $0.uuidString < $1.uuidString } + [Self.staleAnswer]
    for id in stale {
      await phone.send(.projects(.typing(.delegate(.actionAnswered(id, .success(.carriedOut))))))
      await phone.send(.projects(.typing(.delegate(.actionAnswered(id, .failure(TypingActionProblem.interrupted))))))
    }
    let after = (phone.startContent(), phone.requests, phone.state.projects.tabs)
    let isChanged = before.0 != after.0 || before.1 != after.1 || before.2 != after.2
    return (stale.count * 2, isChanged ? "LateAnswersChangeNothing: a late answer changed what is shown" : nil)
  }
}
