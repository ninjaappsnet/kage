import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingLockExplorerTests {
  @Test(.timeLimit(.minutes(30)))
  func everyOrderOfEventsWithTwoSessionsOnOneMacKeepsTypingsPromises() async throws {
    let (walk, seen) = try await explore(.oneMac)
    #expect(walk.worlds.count >= 1_900)
    #expect(walk.steps >= 130_000)
    #expect(walk.lateActions >= 35_000)
    #expect(seen.isReadyAgainAfterLockTyping, "no order locks by hand and types again with a Face ID of its own")
    let missing = Set(TypingWorld.Landmark.allCases).subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(missing == [.connectsElsewhere, .waitsForAnotherMac, .restsWhileAnotherMacIsTypedInto])
  }

  @Test(.timeLimit(.minutes(30)))
  func everyOrderOfEventsOnTwoMacsKeepsOneConnectionToTheRightMac() async throws {
    let (walk, _) = try await explore(.twoMacs)
    #expect(walk.worlds.count >= 3_200)
    #expect(walk.steps >= 135_000)
    #expect(walk.lateActions >= 58_000)
    let missing = Set(TypingWorld.Landmark.allCases).subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(
      missing == [
        .coveredWhileReady, .photoWhileCovered, .fitWaits, .aMessageWithoutATapWaits, .stoppedByItsKey, .twoActionsRun,
      ])
  }

  private func explore(
    _ scope: ExploredTyping.Scope
  ) async throws -> (walk: EventWalk<ExploredTyping>, seen: ExploredTyping.Seen) {
    _ = try TypingPhone()
    let seen = ExploredTyping.Seen()
    let walk = EventWalk { ExploredTyping(scope, seen) }
    try await walk.explore()
    return (walk, seen)
  }
}

struct TypingWorld: Hashable {
  enum Landmark: CaseIterable {
    case ready
    case typesWithoutALiveScreen
    case photoWhileNotLive
    case coveredWhileReady
    case photoWhileCovered
    case actionWaitsForItsConnection
    case actionRuns
    case actionRunsWhileTypingRests
    case rests
    case restsWhileAnotherMacIsTypedInto
    case asksAgainForAnAction
    case fitWaits
    case aMessageWithoutATapWaits
    case twoActionsRun
    case overdue
    case lockedWhileClosing
    case unlockedWhileTheLastConnectionCloses
    case asksWhileTheLastConnectionCloses
    case connectsElsewhere
    case waitsForAnotherMac
    case stoppedMac
    case stoppedByItsKey
  }

  struct Connection: Hashable {
    var isToMini: Bool
    var stage: ScriptedTyping.Stage
    var isToldToClose: Bool
  }

  struct Attach: Hashable {
    var session: String
    var stage: ScriptedTyping.Stage
  }

  var isActive: Bool
  var app: ExploredTyping.Lock
  var lock: ExploredTyping.Lock
  var shown: TypingPhone.Shown
  var isLive: Bool
  var isCovered: Bool
  var studio: ExploredTyping.View
  var mini: ExploredTyping.View
  var connection: Connection?
  var attach: Attach?
  var sendsPhoto: Bool
  var waitsOnMini: Bool?
  var runsOnMini: Bool?
  var runs: Int
  var isOverdue: Bool
  var studioRests: Bool
  var miniRests: Bool
  var waitsToFit: TypingPhone.Shown?
  var waitsToClose: TypingPhone.Shown?
  var runsClosing: [TypingPhone.Shown?]
  var hasAskedForAction: Bool
  var waitsWithoutATap: Bool

  var landmarks: [Landmark] {
    let isOpen = attach?.stage == .open
    let isClosing = connection?.isToldToClose == true
    let reached: [(Landmark, Bool)] = [
      (.ready, isOpen && isLive), (.typesWithoutALiveScreen, isOpen && !isLive),
      (.photoWhileNotLive, sendsPhoto && !isLive),
      (.coveredWhileReady, isOpen && isLive && isCovered), (.photoWhileCovered, sendsPhoto && isCovered),
      (.actionWaitsForItsConnection, lock == .open && waitsOnMini != nil), (.actionRuns, runs > 0),
      (.actionRunsWhileTypingRests, runs > 0 && (runsOnMini == true ? miniRests : studioRests)),
      (.rests, shown == .mini ? miniRests : shown != .list && studioRests),
      (.restsWhileAnotherMacIsTypedInto, isOpen && (shown == .mini ? studioRests : miniRests)),
      (.asksAgainForAnAction, lock == .asking && hasAskedForAction), (.fitWaits, waitsToFit != nil),
      (.aMessageWithoutATapWaits, waitsWithoutATap),
      (.twoActionsRun, runs == 2),
      (.overdue, isOverdue), (.lockedWhileClosing, lock == .locked && isClosing),
      (.unlockedWhileTheLastConnectionCloses, lock == .open && isClosing),
      (.asksWhileTheLastConnectionCloses, lock == .asking && isClosing),
      (.connectsElsewhere, connection.map { $0.isToMini != (shown == .mini) && shown != .list } ?? false),
      (.waitsForAnotherMac, waitsOnMini.map { $0 != connection?.isToMini && connection != nil } ?? false),
      (.stoppedMac, studio == .stopped || mini == .stopped),
      (.stoppedByItsKey, studio == .stoppedByItsKey || mini == .stoppedByItsKey),
    ]
    return reached.filter(\.1).map(\.0)
  }
}

/// The whole app, with a record of what it should do that is kept apart from the reducers' own state.
@MainActor
final class ExploredTyping: WalkedPhone {
  enum Scope {
    case oneMac
    case twoMacs
  }

  /// What only an order of events can show.
  final class Seen {
    var isReadyAgainAfterLockTyping = false

    nonisolated deinit {}
  }

  enum Lock: Hashable {
    case locked
    case asking
    case open
  }

  enum View: Hashable {
    case down
    case up
    case stopped
    case stoppedByItsKey

    var isStopped: Bool { self == .stopped || self == .stoppedByItsKey }
  }

  enum Event: Hashable {
    case leave
    case comeBack
    case glanceAway
    case openApp
    case appAnswer(Bool)
    case show(TypingPhone.Shown)
    case screen
    case viewDrops
    case viewReturns
    case viewStops
    case viewKeyFails
    case typeTapped
    case lock
    case touch
    case answer(Bool)
    case act(onMini: Bool)
    case fit
    /// A message goes out without a tap, for one of this turn of typing or of an earlier one.
    case sendWithoutATap(isOfThisTurn: Bool)
    case connectionOpens
    case connectionFails
    case signatureRefused
    case connectionEnds
    case attachOpens
    case attachFails
    case attachEnds
    case cover
    case uncover
    case type
    case typeTooMuch
    case holdOn
    case typeFromBeforeTheLock
    case sendPhoto
    case sendPhotoOfAnotherSession
    case typeForAnotherSession
    case photoArrives
    case actionDone
    case idle
    case suspend
  }

  private struct Pending {
    var id: UUID
    var isOnMini: Bool
    var closes: TypingPhone.Shown?
    var fits: TypingPhone.Shown?
    var hasAsked = false
    var isWithoutATap = false
  }

  private static let photo = ChosenImage { Data([0xFF, 0xD8, 0xFF]) }
  private static let tooMuch = TypingInput.paste(
    String(repeating: "1", count: DeviceTypingLimit.longestText + 1), pressesReturn: true)

  private let scope: Scope
  private let phone: TypingPhone
  private var isActive = false
  private var app = Lock.locked
  private var lock = Lock.locked
  private var shown = TypingPhone.Shown.list
  private var isLive = false
  private var isCovered = false
  private var views: [PairedMac.ID: View]
  private var waiting: Pending?
  private var running: [Pending] = []
  private var isOverdue = false
  private var written: [ScriptedTyping.Written] = []
  private var requests = 0
  private var hasOwnPass = false
  private var resting: Set<PairedMac.ID> = []
  private var wasLockedByHand = false
  private let seen: Seen
  /// The attach whose last input was a photo's path.
  private var pastedInto: Int?
  private var strayPhoto: String?
  private var saysItWasTooMuch = false
  private var moreThanTheWords: String?
  private var answered: [UUID] = []
  private var drawn = 0
  private static let staleAnswer = UUID()

  init(_ scope: Scope, _ seen: Seen) {
    (self.scope, self.seen) = (scope, seen)
    guard let phone = try? TypingPhone() else { preconditionFailure("The list of Macs couldn't be made.") }
    self.phone = phone
    views = [phone.studio.id: .down, phone.mini.id: .down]
  }

  nonisolated deinit {}

  private var typing: ScriptedTyping { phone.typing }
  private var shownMac: PairedMac { phone.mac(shown) }
  private var isShownUsable: Bool { shown != .list && views[shownMac.id]?.isStopped == false }
  private var shownUsable: TypingPhone.Shown? { isShownUsable ? shown : nil }
  private var isReady: Bool { lock == .open && typing.attach?.stage == .open && isLive }

  var world: TypingWorld {
    TypingWorld(
      isActive: isActive, app: app, lock: lock, shown: shown, isLive: isLive, isCovered: isCovered,
      studio: views[phone.studio.id] ?? .down, mini: views[phone.mini.id] ?? .down,
      connection: typing.connection.map {
        TypingWorld.Connection(
          isToMini: $0.endpoint == phone.mini.endpoint, stage: $0.stage, isToldToClose: $0.isToldToClose)
      },
      attach: typing.attach.map { TypingWorld.Attach(session: $0.session, stage: $0.stage) },
      sendsPhoto: !typing.uploads.isEmpty, waitsOnMini: waiting?.isOnMini, runsOnMini: running.first?.isOnMini,
      runs: running.count, isOverdue: isOverdue,
      studioRests: resting.contains(phone.studio.id), miniRests: resting.contains(phone.mini.id),
      waitsToFit: waiting?.fits, waitsToClose: waiting?.closes.flatMap(shownHere),
      runsClosing: running.map { $0.closes.flatMap(shownHere) }, hasAskedForAction: waiting?.hasAsked == true,
      waitsWithoutATap: waiting?.isWithoutATap == true)
  }

  var events: [Event] {
    (sceneEvents + (app == .open ? appEvents + typingEvents : []) + connectionEvents).filter(isExplored)
  }

  private func shownHere(_ session: TypingPhone.Shown) -> TypingPhone.Shown? {
    scope == .twoMacs && session == .second ? nil : session
  }

  private func isExplored(_ event: Event) -> Bool {
    switch (scope, event) {
    case (.oneMac, .show(.mini)), (.oneMac, .act(onMini: true)): false
    case (.twoMacs, .show(.second)), (.twoMacs, .cover), (.twoMacs, .fit), (.twoMacs, .sendWithoutATap): false
    case (.twoMacs, .typeFromBeforeTheLock), (.twoMacs, .touch), (.twoMacs, .holdOn): false
    case (.twoMacs, .sendPhotoOfAnotherSession), (.twoMacs, .glanceAway), (.twoMacs, .viewKeyFails): false
    default: true
    }
  }

  private var sceneEvents: [Event] {
    guard isActive else { return [.comeBack] }
    let lockEvents: [Event] =
      switch app {
      case .locked: [.openApp]
      case .asking: [.appAnswer(true), .appAnswer(false)]
      case .open: []
      }
    return [.leave, .glanceAway] + lockEvents
  }

  private var appEvents: [Event] {
    var events = TypingPhone.Shown.allCases.filter { $0 != shown }.map(Event.show)
    guard shown != .list else { return events }
    switch views[shownMac.id] {
    case .up: events += isLive ? [.viewDrops] : [.viewDrops, .screen]
    case .down: events += [.viewReturns, .viewStops, .viewKeyFails]
    default: events.append(.viewReturns)
    }
    return events
  }

  private var typingEvents: [Event] {
    var events: [Event] = isCovered ? [.uncover] : []
    if shown != .list {
      events += (isCovered ? [] : [.cover]) + [.type, .typeTooMuch, .holdOn, .typeFromBeforeTheLock, .typeTapped]
    }
    switch lock {
    case .locked: events.append(.touch)
    case .asking: events += [.answer(true), .answer(false), .lock]
    case .open: events += [.touch, .lock, .idle] + (isOverdue ? [] : [.suspend])
    }
    events.append(.sendWithoutATap(isOfThisTurn: false))
    let pending = waiting ?? running.first
    if pending == nil { events.append(.sendWithoutATap(isOfThisTurn: true)) }
    let addsToTheOneThatRuns = scope == .oneMac && running.count == 1 && resting.contains(phone.studio.id)
    events += [true, false].filter { pending == nil || pending?.isOnMini != $0 || addsToTheOneThatRuns }
      .map(Event.act)
    if pending == nil, isShownUsable, !isCovered { events.append(.fit) }
    if lock == .open, typing.attach?.stage == .open, typing.uploads.isEmpty {
      events += [.sendPhoto, .sendPhotoOfAnotherSession, .typeForAnotherSession]
    }
    return events
  }

  private var connectionEvents: [Event] {
    guard let connection = typing.connection else { return [] }
    var events: [Event] = [.connectionEnds]
    if connection.stage == .opening { events = [.connectionOpens, .connectionFails, .signatureRefused] }
    switch typing.attach?.stage {
    case .opening: events += [.attachOpens, .attachFails]
    case .open: events.append(.attachEnds)
    case nil: break
    }
    if !typing.uploads.isEmpty { events.append(.photoArrives) }
    if typing.runsInFlight > 0 { events.append(.actionDone) }
    return events
  }

  func take(_ event: Event) async -> String? {
    let shownBefore = shownUsable
    switch event {
    case .leave, .comeBack, .glanceAway, .openApp, .appAnswer: await takeScene(event)
    case .show, .screen, .viewDrops, .viewReturns, .viewStops, .viewKeyFails: await takeView(event)
    case .typeTapped, .lock, .touch, .answer, .act, .fit, .sendWithoutATap, .idle, .suspend: await takeLock(event)
    case .typeTooMuch: await typeTooMuch()
    case .cover, .uncover:
      isCovered = event == .cover
      await phone.type(.coverChanged(isCovered))
    case .type, .holdOn, .typeFromBeforeTheLock, .typeForAnotherSession:
      await takeKey(event)
    case .sendPhoto, .sendPhotoOfAnotherSession, .photoArrives, .actionDone:
      await takeInput(event)
    default: await takeConnection(event)
    }
    if shownUsable != shownBefore { saysItWasTooMuch = false }
    if isReady, hasOwnPass, wasLockedByHand { seen.isReadyAgainAfterLockTyping = true }
    return brokenPromise
  }

  private func takeScene(_ event: Event) async {
    switch event {
    case .leave:
      (isActive, app, isLive, wasLockedByHand) = (false, .locked, false, false)
      locks()
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.background))
      for (mac, view) in phone.views {
        await phone.after { view.end() }
        if views[mac] != .stopped { views[mac] = .down }
      }
    case .comeBack:
      (isActive, app) = (true, .asking)
      await phone.send(.scenePhaseChanged(.active))
    case .glanceAway:
      locksIfOverdue()
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.active))
    case .openApp:
      app = .asking
      await phone.send(.lock(.unlockTapped))
    case .appAnswer(let isGiven):
      app = isGiven ? .open : .locked
      if isGiven { (lock, hasOwnPass) = (.open, false) }
      await phone.after { isGiven ? phone.biometrics.succeed() : phone.biometrics.fail() }
      guard isGiven else { return }
      await phone.connectViews()
      for mac in views.keys where views[mac] == .down { views[mac] = .up }
    default: break
    }
  }

  private func takeView(_ event: Event) async {
    let view = phone.view(shownMac)
    switch event {
    case .show(let next):
      let wasUsable = isShownUsable
      (shown, isLive) = (next, false)
      if wasUsable || isShownUsable { locksIfOverdue() }
      if isShownUsable { resting.remove(shownMac.id) }
      givesUpWhatFitsAnotherSession()
      await phone.show(next, live: false)
    case .screen:
      isLive = true
      await phone.after { view.send(.screen("question")) }
    case .viewDrops:
      (views[shownMac.id], isLive) = (.down, false)
      await phone.after { view.end() }
    case .viewReturns:
      if views[shownMac.id]?.isStopped == true {
        await phone.send(.projects(.macs(.element(id: shownMac.id, action: .tryAgainTapped))))
      } else {
        await letTheViewRetry()
      }
      views[shownMac.id] = .up
      await phone.connectViews(to: [shownMac])
    case .viewStops, .viewKeyFails:
      await letTheViewRetry()
      views[shownMac.id] = event == .viewStops ? .stopped : .stoppedByItsKey
      stops(shownMac)
      await phone.after { view.refuse(event == .viewStops ? KageSSHError.notAccepted : .keyUnusable) }
    default: break
    }
    if isOverdue, phone.content.lock == .locked { locks() }
  }

  /// Typing asks only for the sake of a Mac; the others stay as they are.
  private func stops(_ mac: PairedMac) {
    let isOnMini = mac == phone.mini
    resting.remove(mac.id)
    if lock == .asking { return locks() }
    locksIfOverdue()
    if waiting?.isOnMini == isOnMini { drops() }
    answered += running.filter { $0.isOnMini == isOnMini }.map(\.id)
    running.removeAll { $0.isOnMini == isOnMini }
  }

  /// The other Mac's view connection is answered meanwhile, so it stays as it is.
  private func letTheViewRetry() async {
    for _ in 0..<6 where phone.view(shownMac).stage == nil {
      await phone.waitForConnections(.seconds(5))
      for mac in [phone.studio, phone.mini] where phone.view(mac).asksInFlight > 0 {
        await phone.after { phone.view(mac).answer(.success(phone.snapshot(of: mac).answer)) }
      }
    }
  }

  private func takeLock(_ event: Event) async {
    switch event {
    case .typeTapped:
      uses()
      await phone.type(.typeTapped)
    case .lock:
      locks()
      wasLockedByHand = true
      await phone.type(.lockTapped)
    case .touch:
      locksIfOverdue()
      await phone.type(.used)
    case .fit: await fit()
    case .sendWithoutATap(let isOfThisTurn): await sendWithoutATap(isOfThisTurn: isOfThisTurn)
    case .answer(let isGiven):
      if isGiven {
        (lock, isOverdue, hasOwnPass) = (.open, false, true)
        givesUpWhatFitsAnotherSession()
        startsIfConnected()
      } else {
        locks()
      }
      await phone.after { isGiven ? phone.biometrics.succeed() : phone.biometrics.fail() }
    case .act(let isOnMini): await act(isOnMini: isOnMini)
    case .idle:
      locks()
      await phone.wait(TypingPhone.fiveMinutes)
    case .suspend:
      isOverdue = true
      phone.suspend(for: TypingPhone.fiveMinutes)
    default: break
    }
  }

  private static func drawnID(_ number: Int) -> UUID {
    UUID(uuidString: "00000000-0000-0000-0000-" + String(format: "%012x", number)) ?? UUID()
  }

  private func act(isOnMini: Bool) async {
    let taken = ([waiting] + running.map { Optional($0) }).compactMap { $0?.closes }
    let action = Pending(
      id: Self.drawnID(drawn + (isOnMini ? 1 : 0)), isOnMini: isOnMini,
      closes: isOnMini ? nil : ([TypingPhone.Shown.first, .second].first { !taken.contains($0) } ?? .first))
    drawn += isOnMini ? 2 : 1
    let mac = isOnMini ? phone.mini : phone.studio
    begins(action, on: mac)
    if isOnMini {
      await phone.send(.projects(.tabs(.newTapped(mac.id, worktree: "/site", .shell))))
    } else {
      let tab = ProjectsFeature.OpenTab(
        mac: mac.id, tab: action.closes == .second ? MacSnapshot.secondTab : MacSnapshot.firstTab)
      await phone.send(.projects(.tabs(.closeTapped(tab))))
      await phone.answerQuestion(toClose: tab)
    }
  }

  private func fit() async {
    let action = Pending(id: Self.drawnID(drawn), isOnMini: shown == .mini, fits: shown)
    drawn += 1
    begins(action, on: shownMac)
    guard let tab = phone.tab(shown) else { return }
    await phone.tap(.fitTapped(tab, TerminalSize(rows: 24, columns: 48)))
  }

  /// It is no use of the app, and neither asks for a Face ID nor wakes a Mac that typing rests on.
  private func sendWithoutATap(isOfThisTurn: Bool) async {
    let action = Pending(id: UUID(), isOnMini: false, isWithoutATap: true)
    let turn = phone.typingState.turn - (isOfThisTurn ? 0 : 1)
    let studio = phone.studio.id
    let mayGo = lock == .open && !isOverdue && isOfThisTurn && !resting.contains(studio) && waiting == nil
    locksIfOverdue()
    if mayGo, views[studio]?.isStopped != true { waiting = action } else { answered.append(action.id) }
    startsIfConnected()
    await phone.type(.run(TypingAction(id: action.id, mac: studio, request: .say(session: "supa-new"), turn: turn)))
  }

  private func begins(_ action: Pending, on mac: PairedMac) {
    locksIfOverdue()
    let isBusy = waiting != nil || running.contains { $0.isOnMini != action.isOnMini }
    guard views[mac.id]?.isStopped != true, lock != .asking, !isBusy else { return answered.append(action.id) }
    waiting = action
    resting.remove(mac.id)
    if lock == .locked { asks() }
    startsIfConnected()
  }

  private func asks() {
    lock = .asking
    waiting?.hasAsked = true
  }

  /// A key or a button for the session on screen.
  private func uses() {
    guard isShownUsable, !isCovered, lock != .asking else { return }
    locksIfOverdue()
    if lock == .locked { return asks() }
    resting.remove(shownMac.id)
  }

  private func givesUpWhatFitsAnotherSession() {
    if lock == .open, let fits = waiting?.fits, fits != shown { drops() }
  }

  private func drops() {
    answered += [waiting].compactMap { $0?.id }
    waiting = nil
  }

  private func startsIfConnected() {
    guard lock == .open, let action = waiting, let connection = typing.connection, connection.stage == .open,
      !connection.isToldToClose, (connection.endpoint == phone.mini.endpoint) == action.isOnMini
    else { return }
    waiting = nil
    running.append(action)
    requests += 1
  }

  private var another: TypingPhone.Shown {
    TypingPhone.Shown.allCases.first { $0 != .list && $0 != shown } ?? .first
  }

  private func takeKey(_ event: Event) async {
    let key = TypingInput.paste("1", pressesReturn: false)
    switch event {
    case .type:
      if writes("1", isKey: true) { pastedInto = nil } else { uses() }
      await phone.press("1")
    case .holdOn:
      if writes("1", isKey: true) {
        pastedInto = nil
      } else if isOverdue {
        if isShownUsable, !isCovered { uses() } else { locks() }
      }
      await phone.holdOn("1")
    case .typeForAnotherSession:
      locksIfOverdue()
      await phone.type(phone.made(key, for: phone.target(another)))
    default:
      locksIfOverdue()
      let made = TypingLockFeature.Made(input: key, session: phone.target(shown), turn: phone.typingState.turn - 1)
      await phone.type(.inputMade(made))
    }
    if isOverdue, phone.content.lock == .locked { locks() }
  }

  /// Only the words come of it, and the lock that was due.
  private func typeTooMuch() async {
    let (before, wasOverdue) = (phone.allButTheWords, isOverdue)
    if isShownUsable, !isCovered { saysItWasTooMuch = true }
    locksIfOverdue()
    await phone.type(phone.made(Self.tooMuch))
    if !wasOverdue, phone.allButTheWords != before { moreThanTheWords = "a text that is too long does something" }
  }

  private func takeInput(_ event: Event) async {
    switch event {
    case .sendPhoto:
      locksIfOverdue()
      await phone.choosePhotos([Self.photo])
    case .sendPhotoOfAnotherSession:
      locksIfOverdue()
      await phone.type(.photosChosen([Self.photo], for: phone.target(another)))
      if !typing.uploads.isEmpty { strayPhoto = "sends a photo chosen for another session" }
    case .photoArrives:
      locksIfOverdue()
      if pastedInto == typing.attaches { _ = writes(" ", isKey: false) }
      if writes("/tmp/kage/device-1.jpg", isKey: false) { pastedInto = typing.attaches }
      await phone.after { typing.answerUpload(.success("/tmp/kage/device-1.jpg")) }
    case .actionDone:
      let finished = running.removeFirst()
      answered.append(finished.id)
      if finished.closes == shown { (shown, isLive) = (.list, false) }
      locksIfOverdue()
      await phone.after { typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: Data()))) }
    default: break
    }
  }

  private func writes(_ text: String, isKey: Bool) -> Bool {
    guard !isOverdue, isReady, !(isKey && isCovered) else { return false }
    written.append(.init(session: phone.session(shown), mac: shownMac.endpoint, text: text))
    if isKey { saysItWasTooMuch = false }
    return true
  }

  private func takeConnection(_ event: Event) async {
    let isInUse = typing.isInUse
    switch event {
    case .connectionOpens:
      if isInUse { locksIfOverdue() }
      await phone.after {
        typing.accept()
        if isInUse { startsIfConnected() }
      }
    case .connectionFails:
      if isInUse { losesItsConnection() } else { locksIfOverdue() }
      await phone.after { typing.refuse(KageSSHError.unreachable) }
    case .signatureRefused:
      if isInUse { signsNoMore() } else { locksIfOverdue() }
      await phone.after { typing.refuse(KageSSHError.keyUnusable) }
    case .connectionEnds:
      if isInUse { losesItsConnection() } else { locksIfOverdue() }
      await phone.after { typing.end() }
    case .attachOpens: await phone.after { typing.openAttach() }
    case .attachFails:
      rests()
      await phone.after { typing.refuseAttach(KageSSHError.closed) }
    case .attachEnds:
      rests()
      await phone.after { typing.endAttach(.ended) }
    default: break
    }
  }

  private func locks() {
    drops()
    cutsOff()
    (lock, isOverdue, hasOwnPass, resting) = (.locked, false, false, [])
  }

  private func locksIfOverdue() { if isOverdue { locks() } }

  private func cutsOff() {
    answered += running.map(\.id)
    running = []
  }

  /// The session is over, but what was sent to the Mac still gets its answer.
  private func rests() {
    let isToMini = typing.connection?.endpoint == phone.mini.endpoint
    resting.insert(isToMini ? phone.mini.id : phone.studio.id)
  }

  private func losesItsConnection() {
    rests()
    drops()
    cutsOff()
    locksIfOverdue()
  }

  private func signsNoMore() {
    guard !isOverdue, let action = waiting, !action.hasAsked, !action.isWithoutATap else { return locks() }
    waiting = nil
    locks()
    waiting = action
    asks()
  }

  private var brokenPromise: String? {
    if let problem = phone.problems.first ?? strayPhoto ?? moreThanTheWords { return problem }
    if (phone.content.inputProblem != nil) != saysItWasTooMuch {
      return "a text that was too long is \(saysItWasTooMuch ? "refused without a word" : "still spoken of")"
    }
    if typing.written != written {
      return "NoStrayInput: wrote \(typing.written.suffix(2)) last, not \(written.suffix(2))"
    }
    if phone.biometrics.isAsking != (app == .asking || lock == .asking) {
      return "OnePromptAtATime: a prompt is \(phone.biometrics.isAsking ? "" : "not ")on screen"
    }
    if (phone.state.root == .locked) != (app != .open) { return "AppOpenOnlyOnScreen: shows \(phone.state.root)" }
    if app != .open, phone.views.values.contains(where: { $0.stage != nil && !$0.isToldToClose }) {
      return "a view connection stays open behind the app's lock"
    }
    if app == .open, phone.state.lock.pass?.isDropped != false { return "typing dropped the app's Face ID" }
    return brokenLock ?? brokenConnection ?? brokenAction
  }

  private var brokenLock: String? {
    let shownLock: Lock =
      switch phone.content.lock {
      case .locked: .locked
      case .asking: .asking
      case .unlocked: .open
      }
    if shownLock != lock { return "UnlockedOnlyByThisFaceID: typing is \(shownLock), not \(lock)" }
    if !isOverdue, phone.content.isReady != isReady { return "says typing is \(isReady ? "not " : "")ready" }
    let shouldRest = lock == .open && isShownUsable && resting.contains(shownMac.id)
    if (phone.content.rest != nil) != shouldRest { return "typing \(shouldRest ? "rests" : "goes on"), unsaid" }
    return nil
  }

  private var brokenConnection: String? {
    guard lock == .open else {
      if typing.attach != nil { return "LockedMeansNoConnection: a session stays attached" }
      return typing.isInUse ? "LockedMeansNoConnection: the connection stays open" : nil
    }
    let isShownServed = isShownUsable && !resting.contains(shownMac.id)
    if let connection = typing.connection, connection.stage == .opening, !connection.isToldToClose,
      resting.contains(connection.endpoint == phone.mini.endpoint ? phone.mini.id : phone.studio.id)
    {
      return "OnlyTheUserTriesAgain: dials a Mac that typing rests on"
    }
    let wanted: PairedMac? =
      if let pending = running.first ?? waiting { pending.isOnMini ? phone.mini : phone.studio } else {
        isShownServed ? shownMac : nil
      }
    guard let wanted else { return typing.attach == nil ? nil : "AttachedToWhatIsShown: nothing to attach to" }
    guard let connection = typing.connection else { return "nothing connects" }
    if connection.isToldToClose { return typing.attach == nil ? nil : "AttachedToWhatIsShown: a closing connection" }
    if connection.endpoint != wanted.endpoint { return "connects to another Mac than the one needed" }
    let shouldAttach = connection.stage == .open && isShownServed && shownMac == wanted
    guard shouldAttach == (typing.attach != nil) else { return "AttachedToWhatIsShown: \(typing.attach as Any)" }
    if let attach = typing.attach, attach.session != phone.session(shown) || attach.mac != shownMac.endpoint {
      return "AttachedToWhatIsShown: \(attach), not \(shown)"
    }
    return nil
  }

  private var brokenAction: String? {
    if typing.requests.count != requests { return "ActionsRunOnlyOnTheirOwnFaceID: ran \(typing.requests.count)" }
    let answers = phone.answered.map(\.action)
    guard answers == answered else { return "answered \(answers.count) actions, not \(answered.count)" }
    let pending = phone.state.projects.tabs.pending.count
    let expected = ([waiting] + running).compactMap(\.self).filter { !$0.isWithoutATap }.count
    return pending == expected ? nil : "\(pending) tab actions are pending, not \(expected)"
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    let actions = lateAppAnswers + lateAnswers + lateConnectionEvents
    let (state, calls) = (phone.state, typing.calls)
    for action in actions {
      phone.store.send(action)
      if phone.state != state { return (actions.count, "a late \(action) changes something") }
    }
    answered.append(Self.staleAnswer)
    await phone.settle()
    let isUnchanged = phone.state == state && typing.calls == calls && typing.written == written
    return (actions.count, isUnchanged ? brokenPromise : "a late action has an effect")
  }

  private var lateAppAnswers: [AppFeature.Action] {
    let attempt = phone.state.lock.attempt
    return (app == .asking ? [attempt - 1] : [attempt - 1, attempt]).flatMap { attempt in
      [.success(ScriptedBiometrics.pass()), .failure(BiometricsProblem.cancelled)].map {
        .lock(.answered(AppLockFeature.Answer(attempt: attempt, result: $0)))
      }
    }
  }

  private var lateAnswers: [AppFeature.Action] {
    let attempt = phone.typingState.attempt
    let answers: [AppFeature.Action] = (lock == .asking ? [attempt - 1] : [attempt - 1, attempt]).flatMap { attempt in
      [.success(ScriptedBiometrics.pass()), .failure(BiometricsProblem.cancelled)].map {
        .projects(.typing(.faceIDAnswered(TypingLockFeature.FaceIDAnswer(attempt: attempt, result: $0))))
      }
    }
    return answers
      + [.projects(.typing(.actionDone(UUID(), .success(KageSSHOutput(exitStatus: 0, output: Data())))))]
      + [
        .projects(
          .typing(.delegate(.actionAnswered(Self.staleAnswer, .success(KageSSHOutput(exitStatus: 0, output: Data()))))))
      ]
      + (lock == .open ? [] : [.projects(.typing(.idleLimitReached))])
  }

  private var lateConnectionEvents: [AppFeature.Action] {
    let state = phone.typingState
    let link = MacLink(
      run: { _, _ in throw KageSSHError.closed }, watch: { _ in AsyncThrowingStream { $0.finish() } },
      chat: { _, _, _ in .none }, close: {}, closed: {}, files: { ScriptedFiles.none },
      named: { _, _ in ScriptedFiles.none },
      type: { _ in throw KageSSHError.closed },
      say: { _, _, _ in throw KageSSHError.closed }, upload: { _, _, _ in throw KageSSHError.closed }, traffic: { 0 })
    let attachment = MacAttachment(write: { _ in true }, close: {}, end: { .ended })
    var events: [TypingLockFeature.Action] = []
    let dialled = state.linksDialled
    for number in typing.connection == nil ? [dialled - 1, dialled] : [dialled - 1] {
      events += [.linkGone(number, nil), .linkGone(number, KageSSHError.notAccepted)]
    }
    for number in state.link == nil ? [dialled - 1, dialled] : [dialled - 1] {
      events.append(.linkOpened(MacConnectionFeature.OpenLink(generation: number, link: link)))
    }
    let last = state.attachesStarted
    for number in state.attach == nil ? [last - 1, last] : [last - 1] {
      events += [
        .attachOpened(TypingLockFeature.OpenAttach(number: number, attachment: attachment)),
        .attachOver(TypingLockFeature.AttachOver(number: number, reason: .ended(.failed))),
        .photoAnswered(
          TypingLockFeature.PhotoAnswer(attach: number, path: .success("/tmp/kage/late.png"))),
      ]
    }
    return events.map { .projects(.typing($0)) }
  }
}
