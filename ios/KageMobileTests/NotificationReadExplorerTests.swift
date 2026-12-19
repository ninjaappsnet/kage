import Foundation
import Testing

@testable import KageMobileKit

/// Every order of taps, snapshots, answers, refusals, dropped connections, locking and leaving, on the real app with
/// at most two requests under way, and every order of what concerns the reads alone with any number of them.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NotificationReadExplorerTests {
  @Test(.timeLimit(.minutes(20)), arguments: ExploredReads.Setting.allCases)
  func everyOrderOfEventsOnTheWholeAppKeepsTheReadsPromises(setting: ExploredReads.Setting) async throws {
    _ = try NewsPhone()
    let walk = EventWalk { ExploredReads(setting) }
    try await walk.explore()
    #expect(walk.worlds.count >= setting.leastWorlds, "in \(walk.steps) steps")
    #expect(walk.lateActions >= 2 * setting.leastWorlds)
    let missing = setting.landmarks.subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(missing == [], "never reached: \(missing)")
  }
}

struct ReadsWorld: Hashable {
  enum Landmark: CaseIterable {
    case answeredBeforeTheSnapshotArrives
    case lostThoughTheMacDidIt
    case lostAndNeverHeard
    case readOnAClosingConnection
    case twoUnderWay
    case waitsForFaceID
    case comesBackWithAReason
    case everythingRead
    case leftWithAReadUnsettled
    case someOfAllRefused
    case theRestOfAllNeverSent
    case aNewOneShowsWhileAllAreMarked
    case viewGoneWithAReadUnsettled
  }

  var isActive: Bool
  var isViewOpen: Bool
  var lock: ExploredReads.Lock
  var connection: ScriptedTyping.Stage?
  var isClosing: Bool
  var record: ReadsRecord
  var onTheLine: Set<ExploredReads.Sent>
  var readLate: Set<ReadsRecord.Item>
  var tapped: Set<ReadsRecord.Tap>

  var landmarks: [Landmark] {
    let claims = record.claims
    let lost = claims.filter { $0.value.stage == .lost }.keys
    let reached: [(Landmark, Bool)] = [
      (
        .answeredBeforeTheSnapshotArrives,
        record.unreadWhenAsked != nil && claims.values.contains { $0.stage == .answered }
      ),
      (.lostThoughTheMacDidIt, lost.contains { $0.items.isDisjoint(with: record.unread) }),
      (.lostAndNeverHeard, onTheLine.isEmpty && lost.contains { $0.items.isSubset(of: record.unread) }),
      (.readOnAClosingConnection, isClosing && onTheLine.contains { !$0.isDone }),
      (.twoUnderWay, claims.count > 1 && claims.values.allSatisfy { $0.stage == .sent }),
      (.waitsForFaceID, lock == .asking), (.comesBackWithAReason, !record.reasons.isEmpty),
      (.everythingRead, isActive && record.reported.isEmpty),
      (.leftWithAReadUnsettled, !isActive && !claims.isEmpty),
      (.someOfAllRefused, claims.values.contains(where: \.isPartlyRefused)),
      (
        .theRestOfAllNeverSent,
        onTheLine.isEmpty
          && lost.contains { $0.items.count == 2 && $0.items.intersection(record.unread).count == 1 }
      ),
      (.aNewOneShowsWhileAllAreMarked, record.shown == [.third] && !claims.isEmpty),
      (.viewGoneWithAReadUnsettled, isActive && !isViewOpen && !claims.isEmpty),
    ]
    return reached.filter(\.1).map(\.0)
  }
}

/// The whole app and what the Mac did, against the record of what should show.
@MainActor
final class ExploredReads: WalkedPhone {
  typealias Item = ReadsRecord.Item
  typealias Scope = ReadsRecord.Scope

  enum Setting: CaseIterable {
    /// One of two is marked read and then all, which is the other one.
    case oneAndAll
    /// The same, in either order, while the Mac counts one more than it lists.
    case oneAndTheWholeWorktree
    /// Both are marked read at once while a new one arrives, and the view connection drops at any time.
    case allWhileAnotherArrives

    /// Each is tapped once, the second while the first is under way: after that it is a first tap again. More taps are
    /// left to the walk of the reads alone.
    var taps: [ReadsRecord.Tap] { self == .allWhileAnotherArrives ? [.all] : [.one(.first), .all] }

    /// Leaving, and locking before Face ID answers, do the same to one request under way as to two.
    var canLeave: Bool { self == .allWhileAnotherArrives }

    var leastWorlds: Int { 900 }

    var landmarks: Set<ReadsWorld.Landmark> {
      let missing: Set<ReadsWorld.Landmark> =
        switch self {
        case .oneAndAll, .oneAndTheWholeWorktree:
          [
            .someOfAllRefused, .theRestOfAllNeverSent, .aNewOneShowsWhileAllAreMarked, .viewGoneWithAReadUnsettled,
            .leftWithAReadUnsettled,
          ]
        case .allWhileAnotherArrives: [.twoUnderWay]
        }
      return Set(ReadsWorld.Landmark.allCases).subtracting(missing)
    }
  }

  enum Lock: Hashable {
    case locked
    case asking
    case open
  }

  struct Sent: Hashable {
    var scope: Scope
    /// Nil for the whole worktree.
    var item: Item?
    var isDone = false

    var items: Set<Item> { item.map { [$0] } ?? scope.items }
  }

  enum Event: Hashable {
    case leave
    case comeBack
    case viewDrops
    case viewReturns
    case snapshotAsked
    /// With what was unread when it was asked for, or with what is unread now.
    case snapshotArrives(asItWas: Bool)
    case anotherArrives
    case markRead(ReadsRecord.Tap)
    case faceID(Bool)
    case lock
    case connectionOpens
    case connectionFails
    case connectionEnds
    case macDoes(Sent)
    case macAnswers(Sent)
    case macRefuses(Sent)
  }

  private let setting: Setting
  private let news: NewsPhone
  private var record: ReadsRecord
  private var isActive = false
  private var isViewOpen = false
  private var lock = Lock.locked
  private var onTheLine: [Sent] = []
  private var requests: [DeviceGateRequest] = []
  private var hasAnotherArrived: Bool
  /// What the Mac read only after the phone had given up on the answer.
  private var readLate: Set<Item> = []
  private var refused: Set<Item> = []
  private var tapped: Set<ReadsRecord.Tap> = []

  init(_ setting: Setting) {
    self.setting = setting
    record = ReadsRecord(
      unread: [.first, .second], unlisted: setting == .oneAndTheWholeWorktree ? [.second] : [])
    hasAnotherArrived = setting != .allWhileAnotherArrives
    guard let news = try? NewsPhone() else { preconditionFailure("The list of Macs couldn't be made.") }
    self.news = news
  }

  nonisolated deinit {}

  private var phone: TypingPhone { news.phone }
  private var typing: ScriptedTyping { news.typing }
  private var view: ScriptedMac { phone.view(phone.studio) }

  var world: ReadsWorld {
    ReadsWorld(
      isActive: isActive, isViewOpen: isViewOpen, lock: lock, connection: typing.connection?.stage,
      isClosing: typing.connection?.isToldToClose == true, record: record, onTheLine: Set(onTheLine),
      readLate: readLate, tapped: tapped)
  }

  /// What was asked for is answered and reported; only the same would follow.
  private var isOver: Bool { !tapped.isEmpty && record.claims.isEmpty && onTheLine.isEmpty }

  var events: [Event] {
    guard !isOver else { return [] }
    guard isActive else { return [.comeBack] + lineEvents }
    var events: [Event] = setting.canLeave ? [.leave] : []
    if setting == .allWhileAnotherArrives { events.append(isViewOpen ? .viewDrops : .viewReturns) }
    if !hasAnotherArrived, !record.claims.isEmpty { events.append(.anotherArrives) }
    if isViewOpen {
      if let before = record.unreadWhenAsked {
        events += (before == record.unread ? [true] : [true, false]).map(Event.snapshotArrives)
      } else {
        events.append(.snapshotAsked)
      }
    }
    events += taps.map(Event.markRead)
    switch lock {
    case .locked: break
    case .asking: events += [.faceID(true), .faceID(false)] + (setting.canLeave ? [.lock] : [])
    case .open: events.append(.lock)
    }
    return events + lineEvents
  }

  private var taps: [ReadsRecord.Tap] {
    setting.taps.filter { tap in
      !tapped.contains(tap) && record.scope(of: tap) != nil
        && (setting != .oneAndAll || tap != .all || tapped.contains(.one(.first)))
    }
  }

  private var lineEvents: [Event] {
    guard let connection = typing.connection else { return [] }
    guard connection.stage == .open else { return [.connectionOpens, .connectionFails] }
    var events: [Event] = [.connectionEnds]
    for sent in onTheLine {
      if !sent.isDone { events.append(.macDoes(sent)) }
      if !connection.isToldToClose { events.append(sent.isDone ? .macAnswers(sent) : .macRefuses(sent)) }
    }
    return events
  }

  func take(_ event: Event) async -> String? {
    let shownBefore = record.shown
    refused = []
    switch event {
    case .leave, .comeBack, .viewDrops, .viewReturns, .snapshotAsked, .snapshotArrives: await takeView(event)
    case .anotherArrives:
      hasAnotherArrived = true
      record.unread.insert(.third)
    case .markRead(let tap): await markRead(tap)
    case .faceID, .lock: await takeLock(event)
    default: await takeLine(event)
    }
    return brokenPromise(since: shownBefore)
  }

  private func takeView(_ event: Event) async {
    switch event {
    case .leave:
      (isActive, isViewOpen) = (false, false)
      record.dropView()
      locks()
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.background))
      for view in phone.views.values { await phone.after { view.end() } }
    case .comeBack:
      (isActive, lock) = (true, .open)
      await phone.send(.scenePhaseChanged(.active))
      await phone.after { phone.biometrics.succeed() }
      await openView()
    case .viewDrops:
      isViewOpen = false
      record.dropView()
      await phone.after { view.end() }
    case .viewReturns:
      for _ in 0..<6 where view.stage == nil {
        await phone.waitForConnections(.seconds(5))
        await answerMini()
      }
      await openView()
    case .snapshotAsked:
      await phone.waitForConnections(.seconds(5))
      record.ask()
      await answerMini()
    case .snapshotArrives(let asItWas):
      let written = asItWas ? record.unreadWhenAsked ?? [] : record.unread
      record.arrives(written)
      let answer = MacSnapshot.studio().answer([
        NewsPhone.place: ReadsRecord.news(written, unlisted: record.unlisted)
      ])
      await phone.after { view.answer(.success(answer)) }
    default: break
    }
  }

  private func openView() async {
    await phone.after { view.accept() }
    isViewOpen = true
    record.ask()
    let mini = phone.view(phone.mini)
    if mini.stage == .opening { await phone.after { mini.accept() } }
    await answerMini()
  }

  private func answerMini() async {
    let mini = phone.view(phone.mini)
    guard mini.asksInFlight > 0 else { return }
    await phone.after { mini.answer(.success(MacSnapshot.mini().answer(["/site": .nothing]))) }
  }

  private func markRead(_ tap: ReadsRecord.Tap) async {
    tapped.insert(tap)
    if let scope = record.scope(of: tap) {
      let isBusy = lock == .asking || record.claims.values.contains { $0.stage == .waits }
      record.begin(scope)
      if isBusy { record.fail(scope) } else if lock == .locked { lock = .asking }
      sendsIfConnected()
    }
    let notification: UUID? = if case .one(let item) = tap { Item.ids[item] } else { nil }
    await news.markRead(notification)
  }

  private func takeLock(_ event: Event) async {
    switch event {
    case .faceID(let isGiven):
      if isGiven { lock = .open } else { locks() }
      sendsIfConnected()
      await phone.after { isGiven ? phone.biometrics.succeed() : phone.biometrics.fail() }
    default:
      locks()
      await phone.type(.lockTapped)
    }
  }

  private func takeLine(_ event: Event) async {
    let isInUse = typing.isInUse
    switch event {
    case .connectionOpens:
      await phone.after {
        typing.accept()
        if isInUse { sendsIfConnected() }
      }
    case .connectionFails:
      if isInUse { losesTheConnection() }
      await phone.after { typing.refuse(KageSSHError.unreachable) }
    case .connectionEnds:
      if isInUse { losesTheConnection() }
      onTheLine = []
      await phone.after { typing.end() }
    case .macDoes(let sent):
      if let index = onTheLine.firstIndex(of: sent) { onTheLine[index].isDone = true }
      if record.claims[sent.scope]?.stage != .sent { readLate.formUnion(sent.items.intersection(record.unread)) }
      record.unread.subtract(sent.items)
    case .macAnswers(let sent): await answer(sent, isRefused: false)
    case .macRefuses(let sent): await answer(sent, isRefused: true)
    default: break
    }
  }

  private func answer(_ sent: Sent, isRefused: Bool) async {
    guard let index = onTheLine.firstIndex(of: sent) else { return }
    onTheLine.remove(at: index)
    let all = sent.scope.requests
    let next = (all.firstIndex(of: sent.item) ?? 0) + 1
    if isRefused, all.count == 1 {
      record.fail(sent.scope)
      refused = sent.items
    } else {
      if isRefused { record.claims[sent.scope]?.isPartlyRefused = true }
      if next < all.count { send(all[next], of: sent.scope) } else { record.settle(sent.scope, isLost: false) }
    }
    await news.macAnswers(isRefused ? NewsPhone.refused("no") : NewsPhone.done, at: index)
  }

  private func sendsIfConnected() {
    guard lock == .open, let scope = record.claims.first(where: { $0.value.stage == .waits })?.key,
      typing.connection?.stage == .open, typing.isInUse
    else { return }
    record.claims[scope]?.stage = .sent
    send(scope.requests[0], of: scope)
  }

  private func send(_ item: Item?, of scope: Scope) {
    onTheLine.append(Sent(scope: scope, item: item))
    requests.append(
      .readNotifications(worktreeID: NewsPhone.place, notificationID: item.flatMap { Item.ids[$0] }))
  }

  private func locks() {
    lock = .locked
    losesTheConnection()
  }

  private func losesTheConnection() {
    for (scope, claim) in record.claims {
      if claim.stage == .waits { record.fail(scope) }
      if claim.stage == .sent { record.settle(scope, isLost: true) }
    }
  }

  private func brokenPromise(since before: Set<Item>) -> String? {
    if let problem = phone.problems.first { return problem }
    if phone.biometrics.isAsking != (lock == .asking) { return "Face ID \(lock == .asking ? "isn't" : "is") asked" }
    let again = record.shown.subtracting(before).subtracting(record.unread).subtracting(refused).subtracting(readLate)
    if !again.isEmpty { return "what the Mac marked read shows as unread again: \(again)" }
    if typing.requests != requests { return "sent \(typing.requests), not one for each tap: \(requests)" }
    let reads = news.projects.unread.reads[phone.studio.id]
    return record.mismatch(news.ids, count: news.unread.count, reads?.problems ?? [])
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard let mac = phone.state.projects.macs[id: phone.studio.id],
      let whole = try? MacSnapshot.decode(
        MacSnapshot.studio().answer([
          NewsPhone.place: ReadsRecord.news(Set(Item.allCases), unlisted: [])
        ]).output)
    else { return (0, nil) }
    let generations = isViewOpen ? [mac.generation - 1] : [mac.generation - 1, mac.generation]
    let actions: [AppFeature.Action] =
      generations.map {
        .projects(.macs(.element(id: mac.id, action: .snapshotAnswered($0, .success(.snapshot(whole))))))
      } + [.projects(.typing(.delegate(.actionAnswered(UUID(), .success(NewsPhone.done)))))]
    let (state, calls) = (phone.state, typing.calls)
    for action in actions {
      phone.store.send(action)
      if phone.state != state { return (actions.count, "a late \(action) changes something") }
    }
    await phone.settle()
    return (actions.count, phone.state == state && typing.calls == calls ? nil : "a late action has an effect")
  }
}
