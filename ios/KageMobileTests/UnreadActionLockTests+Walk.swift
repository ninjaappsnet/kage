import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// Merging #12 while the Mac may report another pull request at any step, on the real app.
extension UnreadActionLockTests {
  @Test(.timeLimit(.minutes(20)))
  func inNoOrderOfEventsIsAnotherPullRequestMergedThanTheOneInTheQuestion() async throws {
    _ = try NewsPhone()
    let walk = EventWalk { ExploredMerge() }
    try await walk.explore()
    #expect(walk.worlds.count >= 200)
    #expect(walk.lateActions >= 200)
    let missing = Set(MergeWorld.Landmark.allCases).subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(missing == [], "never reached: \(missing)")
  }
}

struct MergeWorld: Hashable {
  enum Landmark: CaseIterable {
    case changedUnderTheQuestion
    case changedDuringFaceID
    case changedWhileItRuns
    case saysWhyItWasHeldBack
    case saysWhatTheGateRefused
    case saysNobodyKnows
    case taken
    case leftWithTheConnectionClosing
  }

  var isActive: Bool
  var lock: ExploredMerge.Lock
  var connection: ScriptedTyping.Stage?
  var isClosing: Bool
  var reported: ExploredMerge.Report
  var isQuestionShown: Bool
  var stage: ExploredMerge.Stage
  var notice: ExploredMerge.Notice?

  var landmarks: [Landmark] {
    let isChanged = reported != .asTapped
    let reached: [(Landmark, Bool)] = [
      (.changedUnderTheQuestion, isQuestionShown && isChanged),
      (.changedDuringFaceID, lock == .asking && stage == .waits && isChanged),
      (.changedWhileItRuns, stage == .runs && isChanged),
      (.saysWhyItWasHeldBack, notice?.kind == .outdated), (.saysWhatTheGateRefused, notice?.kind == .refused),
      (.saysNobodyKnows, notice?.kind == .lost), (.taken, notice?.kind == .taken),
      (.leftWithTheConnectionClosing, !isActive && isClosing),
    ]
    return reached.filter(\.1).map(\.0)
  }
}

/// The whole app, with a record of what it should send and say that is kept apart from the app's own.
@MainActor
final class ExploredMerge: WalkedPhone {
  enum Lock: Hashable {
    case locked
    case asking
    case open
  }

  enum Stage: Hashable {
    case idle
    case waits
    case runs
  }

  enum Report: Hashable, CaseIterable {
    case asTapped
    case conflicting
    case another
    case merged
    case gone

    var news: MacNews {
      switch self {
      case .asTapped: .pullRequest()
      case .conflicting: .pullRequest(["mergeable": "CONFLICTING"])
      case .another: .pullRequest(["number": 13])
      case .merged: .pullRequest(["state": "MERGED"])
      case .gone: .nothing
      }
    }

    var reason: String {
      switch self {
      case .asTapped: ""
      case .conflicting: "#12 can't be merged now: Merge conflicts. Nothing was merged."
      case .another: "#12 was replaced by #13. Nothing was merged."
      case .merged: "#12 was merged already. Nothing was sent to Studio."
      case .gone: "Studio no longer shows #12 for this worktree. Nothing was merged."
      }
    }

    /// The same pull request in the same state, so what was said about it still holds.
    func isAbout(_ other: Report) -> Bool { self == other || Set([self, other]) == [.asTapped, .conflicting] }
  }

  struct Notice: Hashable {
    enum Kind: Hashable {
      case outdated
      case notSent
      case notReached
      case refused
      case lost
      case taken
    }

    var kind: Kind
    var about: Report

    func holds(for report: Report) -> Bool { kind == .taken ? about == report : about.isAbout(report) }

    func isSaid(by text: String) -> Bool {
      switch kind {
      case .outdated: text == about.reason
      case .notSent: text.hasPrefix("It wasn't merged. Nothing was done on the Mac")
      case .notReached:
        text == "It wasn't merged. Nothing was done on the Mac. Kage couldn't reach the Mac."
      case .refused: text == "It wasn't merged. " + DeviceGateRefusal.otherPullRequest.message
      case .lost: text == TypingActionProblem.interrupted.errorDescription
      case .taken: text.hasPrefix("Studio took the request.")
      }
    }
  }

  enum Event: Hashable {
    case leave
    case comeBack
    case reports(Report)
    case tap
    case confirm
    case cancel
    case dismissNotice
    case faceID(Bool)
    case lock
    case connectionOpens
    case connectionFails
    case connectionEnds
    case macTakesIt
    case macRefuses
  }

  private let news: NewsPhone
  private var isActive = false
  private var lock = Lock.locked
  private var reported = Report.asTapped
  private var isQuestionShown = false
  private var stage = Stage.idle
  private var notice: Notice?
  private var sent = 0

  init() {
    guard let news = try? NewsPhone() else { preconditionFailure("The list of Macs couldn't be made.") }
    self.news = news
  }

  nonisolated deinit {}

  private var phone: TypingPhone { news.phone }
  private var typing: ScriptedTyping { news.typing }

  var world: MergeWorld {
    MergeWorld(
      isActive: isActive, lock: lock, connection: typing.connection?.stage,
      isClosing: typing.connection?.isToldToClose == true, reported: reported, isQuestionShown: isQuestionShown,
      stage: stage, notice: notice)
  }

  var events: [Event] {
    guard isActive else { return [.comeBack] + connectionEvents }
    var events = [Event.leave] + Report.allCases.filter { $0 != reported }.map(Event.reports)
    if isQuestionShown { events += [.confirm, .cancel] }
    if !isQuestionShown, stage == .idle, reported == .asTapped { events.append(.tap) }
    if notice != nil { events.append(.dismissNotice) }
    switch lock {
    case .locked: break
    case .asking: events += [.faceID(true), .faceID(false), .lock]
    case .open: events.append(.lock)
    }
    return events + connectionEvents
  }

  private var connectionEvents: [Event] {
    guard let connection = typing.connection else { return [] }
    guard connection.stage == .open else { return [.connectionOpens, .connectionFails] }
    return [.connectionEnds] + (stage == .runs ? [.macTakesIt, .macRefuses] : [])
  }

  func take(_ event: Event) async -> String? {
    switch event {
    case .leave, .comeBack, .reports: await takeView(event)
    case .tap, .confirm, .cancel, .dismissNotice: await takeTap(event)
    case .faceID, .lock: await takeLock(event)
    default: await takeConnection(event)
    }
    await phone.waitForAlerts()
    return brokenPromise
  }

  private func takeView(_ event: Event) async {
    switch event {
    case .leave:
      (isActive, isQuestionShown) = (false, false)
      locks()
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.background))
      for view in phone.views.values { await phone.after { view.end() } }
    case .comeBack:
      (isActive, lock) = (true, .open)
      await news.arrive(reported.news)
      await news.send(.shownChanged(news.studio))
    case .reports(let report):
      reported = report
      if notice?.holds(for: report) == false { notice = nil }
      goesOn()
      await news.reports(report.news)
    default: break
    }
  }

  private func takeTap(_ event: Event) async {
    switch event {
    case .tap:
      isQuestionShown = true
      await news.tap(.merge)
    case .confirm:
      (isQuestionShown, stage, notice) = (false, .waits, nil)
      if reported != .asTapped { holdsBack() } else if lock == .locked { lock = .asking }
      goesOn()
      await news.confirm(.merge)
    case .cancel:
      isQuestionShown = false
      await phone.send(.projects(.alert(.dismiss)))
    default:
      notice = nil
      await news.send(.noticeDismissed(news.studio))
    }
  }

  private func takeLock(_ event: Event) async {
    switch event {
    case .faceID(let isGiven):
      if isGiven { lock = .open } else { locks() }
      goesOn()
      await phone.after { isGiven ? phone.biometrics.succeed() : phone.biometrics.fail() }
    default:
      locks()
      await phone.type(.lockTapped)
    }
  }

  private func takeConnection(_ event: Event) async {
    let isInUse = typing.isInUse
    switch event {
    case .connectionOpens:
      await phone.after {
        typing.accept()
        if isInUse { goesOn() }
      }
    case .connectionFails:
      if isInUse { losesTheConnection(.notReached) }
      await phone.after { typing.refuse(KageSSHError.unreachable) }
    case .connectionEnds:
      if isInUse { losesTheConnection(.notReached) }
      await phone.after { typing.end() }
    case .macTakesIt:
      ends(.taken)
      await news.macAnswers()
    default:
      ends(.refused)
      await news.macAnswers(NewsPhone.refused(DeviceGateRefusal.otherPullRequest.message))
    }
  }

  /// What waits is held back or sent as soon as that can be decided.
  private func goesOn() {
    guard stage == .waits, lock == .open else { return }
    if reported != .asTapped { return holdsBack() }
    guard typing.connection?.stage == .open, typing.isInUse else { return }
    (stage, sent) = (.runs, sent + 1)
  }

  private func holdsBack() { (stage, notice) = (.idle, Notice(kind: .outdated, about: reported)) }

  private func locks() {
    lock = .locked
    losesTheConnection(.notSent)
  }

  private func losesTheConnection(_ waited: Notice.Kind) {
    switch stage {
    case .idle: break
    case .waits: ends(waited)
    case .runs: ends(.lost)
    }
  }

  /// The words are about the pull request as it was when the request was made.
  private func ends(_ kind: Notice.Kind) {
    stage = .idle
    let said = Notice(kind: kind, about: .asTapped)
    notice = said.holds(for: reported) ? said : nil
  }

  private var brokenPromise: String? {
    if let problem = phone.problems.first { return problem }
    let requests = Array(
      repeating: DeviceGateRequest.pullRequest(worktreeID: NewsPhone.place, number: 12, .merge), count: sent)
    if typing.requests != requests { return "sent \(typing.requests), not \(requests)" }
    if (news.projects.alert != nil) != isQuestionShown { return "asks \(news.projects.alert as Any)" }
    let isMarked = news.projects.pullRequests.hasProblem(news.studio)
    if isMarked != (notice.map { $0.kind != .taken } ?? false) { return "the row is \(isMarked ? "" : "not ")marked" }
    guard isActive else { return nil }
    let said = news.pullRequest?.notice
    if stage != .idle { return said?.isWorking == true ? nil : "says \(said as Any) while it waits" }
    guard let notice else { return said.map { "says \($0.text)" } }
    return said.map { notice.isSaid(by: $0.text) } == true ? nil : "says \(said as Any), not \(notice)"
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    let (state, calls) = (phone.state, typing.calls)
    await phone.type(.delegate(.actionAnswered(UUID(), .success(NewsPhone.done))))
    return (1, phone.state == state && typing.calls == calls ? nil : "a late answer changes something")
  }
}
