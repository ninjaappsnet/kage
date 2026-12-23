import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct AlertQueueWalkTests {
  @Test(.timeLimit(.minutes(20)), arguments: ExploredAlerts.News.allCases)
  func inNoOrderOfAsksFailuresAnswersAndTakeBacksIsAnAlertLostOrShownOverAnotherOrHeldBackForGood(
    _ news: ExploredAlerts.News
  ) async throws {
    _ = try TypingPhone()
    let walk = EventWalk { ExploredAlerts(news) }
    try await walk.explore()
    #expect(walk.worlds.count >= 100)
    #expect(walk.steps >= 500)
    let missing = Set(AlertWorld.Landmark.allCases).subtracting(walk.worlds.flatMap(\.landmarks))
    #expect(missing == [], "never reached: \(missing)")
  }
}

enum AlertKind: Hashable, CaseIterable {
  case forgetQuestion
  case closeQuestion
  case newTabFailure
  case closeTabFailure
  case forgetFailure

  var title: String {
    switch self {
    case .forgetQuestion: "Forget Studio?"
    case .closeQuestion: "Close claude?"
    case .newTabFailure: "Couldn't Open a New Tab"
    case .closeTabFailure: "Couldn't Close Tab"
    case .forgetFailure: "Couldn't Forget Studio"
    }
  }
}

struct AlertWorld: Hashable {
  enum Landmark: CaseIterable {
    case failureBehindAQuestion
    case failureInTheStepThatClearedAQuestion
    case shownQuestionTakenBackWithOthersWaiting
    case waitingQuestionTakenBack
    case gapOpenWithAlertsWaiting
    case gapOpenWithNothingWaiting
    case queueDrained
    case alertMovedToTheNewsScreen
    case alertMovedBackFromTheNewsScreen
    case newsScreenMovedDuringAnAlertsGap
  }

  var isActive: Bool
  var shown: AlertKind?
  var waiting: [AlertKind]
  var isGapOpen: Bool
  var isGapLong: Bool
  var isOnScreen: Bool
  var hasTab: Bool
  var isNewsShown: Bool
  var wasGapOpen: Bool
  var lastEvent: ExploredAlerts.Event?

  var landmarks: [Landmark] {
    guard isActive else { return [] }
    let questions: Set<AlertKind> = [.forgetQuestion, .closeQuestion]
    let reached: [(Landmark, Bool)] = [
      (.failureBehindAQuestion, shown.map(questions.contains) == true && !Set(waiting).isDisjoint(with: failures)),
      (.failureInTheStepThatClearedAQuestion, lastEvent == .confirmClose && isGapOpen && waiting == [.closeTabFailure]),
      (.shownQuestionTakenBackWithOthersWaiting, lastEvent == .leave && isGapOpen),
      (.waitingQuestionTakenBack, lastEvent == .leave && shown != nil && !isOnScreen),
      (.gapOpenWithAlertsWaiting, isGapOpen && !waiting.isEmpty),
      (.gapOpenWithNothingWaiting, isGapOpen && waiting.isEmpty),
      (.queueDrained, lastEvent == .gapElapses && waiting.isEmpty && shown != nil),
      (.alertMovedToTheNewsScreen, lastEvent == .newsOpens && !waiting.isEmpty),
      (.alertMovedBackFromTheNewsScreen, lastEvent == .newsCloses && !waiting.isEmpty),
      (.newsScreenMovedDuringAnAlertsGap, (lastEvent == .newsOpens || lastEvent == .newsCloses) && wasGapOpen),
    ]
    return reached.filter(\.1).map(\.0)
  }

  private var failures: Set<AlertKind> { [.newTabFailure, .closeTabFailure, .forgetFailure] }
}

/// The whole app with a model of which alert is on screen, which wait, and when the next may come.
@MainActor
final class ExploredAlerts: WalkedPhone {
  private struct Refused: Error {}
  private static let staleAnswer = UUID()

  enum Event: Hashable {
    case comeBack
    case askForget
    case askClose
    case failNewTab
    case failForget
    case tabLeaves
    case tabReturns
    case confirmClose
    case dismiss
    case gapElapses
    case newsOpens
    case newsCloses
    case leave
  }

  /// What covers the projects and shows their alerts.
  enum News: CaseIterable {
    case unread
    case namedFile
    case projectFiles
    case notificationSettings
    case addingMac
  }

  private let phone: TypingPhone
  private let news: News
  private var isActive = false
  private var shown: AlertKind?
  private var waiting: [AlertKind] = []
  private var isGapOpen = false
  private var isGapLong = false
  private var wasGapOpen = false
  private var isNewsShown = false
  private var isOnScreen = false
  private var hasTab = true
  private var lastEvent: Event?
  private var titleBefore: String?

  init(_ news: News) {
    self.news = news
    guard let phone = try? TypingPhone() else { preconditionFailure("The list of Macs couldn't be made.") }
    self.phone = phone
  }

  nonisolated deinit {}

  var world: AlertWorld {
    AlertWorld(
      isActive: isActive, shown: shown, waiting: waiting, isGapOpen: isGapOpen, isGapLong: isGapLong,
      isOnScreen: isOnScreen, hasTab: hasTab, isNewsShown: isNewsShown, wasGapOpen: wasGapOpen, lastEvent: lastEvent)
  }

  private var isHeld: Bool { shown != nil || waiting.contains(.forgetQuestion) }
  private var count: Int { (shown == nil ? 0 : 1) + waiting.count }
  private func has(_ kind: AlertKind) -> Bool { shown == kind || waiting.contains(kind) }

  var events: [Event] {
    guard isActive else { return [.comeBack] }
    var events: [Event] = []
    if isGapOpen { events.append(.gapElapses) }
    guard isOnScreen else { return events }
    if count < (news == .unread ? 3 : 2) {
      if !has(.forgetQuestion) { events.append(.askForget) }
      if !has(.newTabFailure) { events.append(.failNewTab) }
      if !has(.forgetFailure) { events.append(.failForget) }
      if hasTab ? !has(.closeQuestion) : !has(.closeTabFailure) { events.append(.askClose) }
    }
    if !isGapOpen { events.append(hasTab ? .tabLeaves : .tabReturns) }
    if shown == .closeQuestion, !hasTab { events.append(.confirmClose) }
    if shown != nil { events.append(.dismiss) }
    events.append(isNewsShown ? .newsCloses : .newsOpens)
    events.append(.leave)
    return events
  }

  private func comeBack() async {
    await phone.arrive()
    if news == .namedFile {
      await phone.refresh(studio: studio)
      await phone.send(.projects(.tabOpened(chat)))
    }
    (isActive, isOnScreen) = (true, true)
  }

  func take(_ event: Event) async -> String? {
    lastEvent = event
    wasGapOpen = [.newsOpens, .newsCloses].contains(event) && isGapOpen
    switch event {
    case .comeBack: await comeBack()
    case .askForget:
      await phone.send(.projects(.forgetTapped(phone.studio.id)))
      offer(.forgetQuestion)
    case .askClose:
      await phone.tap(.closeTapped(phone.firstTab))
      offer(hasTab ? .closeQuestion : .closeTabFailure)
    case .failNewTab:
      await phone.tap(.newTapped(phone.studio.id, worktree: "/gone", .shell))
      offer(.newTabFailure)
    case .failForget:
      await phone.send(.projects(.forgetFinished(phone.studio.id, .failure(Refused()))))
      offer(.forgetFailure)
    case .tabLeaves:
      await phone.refresh(studio: studio.removing(tab: MacSnapshot.firstTab))
      hasTab = false
    case .tabReturns:
      await phone.refresh(studio: studio)
      hasTab = true
    case .confirmClose:
      await phone.confirmClose(phone.firstTab)
      shown = nil
      waiting.append(.closeTabFailure)
      isGapOpen = true
    case .dismiss:
      await phone.dismissAlert()
      shown = nil
      isGapOpen = true
    case .gapElapses:
      if isGapLong {
        await phone.waitForAlerts(AlertQueue.gap)
        if let problem = brokenPromise { return problem }
        await phone.waitForAlerts(AlertQueue.screenGap - AlertQueue.gap)
      } else {
        await phone.waitForAlerts(AlertQueue.gap)
      }
      (isGapOpen, isGapLong) = (false, false)
      present()
    case .newsOpens, .newsCloses:
      isNewsShown = event == .newsOpens
      await show(isNewsShown)
      if let moved = shown { waiting.insert(moved, at: 0) }
      shown = nil
      (isGapOpen, isGapLong) = (true, true)
    case .leave:
      await phone.send(.projects(.onScreenChanged(false)))
      isOnScreen = false
      takeBackCloseQuestion()
    }
    return brokenPromise
  }

  private var studio: MacSnapshot {
    news == .namedFile ? .withClaude(in: [MacSnapshot.secondTab]) : .studio()
  }

  private var chat: ProjectsFeature.OpenTab {
    ProjectsFeature.OpenTab(mac: phone.studio.id, tab: MacSnapshot.secondTab)
  }

  private func show(_ isShown: Bool) async {
    switch news {
    case .unread: await phone.send(.projects(.unread(.shownChanged(isShown))))
    case .namedFile where isShown:
      var file = FilesFeature.NamedFile.scripted("/tmp/out", on: phone.studio.id)
      file.tab = chat
      await phone.send(.projects(.namedFileTapped(file)))
    case .namedFile: await phone.send(.projects(.named(.dismiss)))
    case .projectFiles where isShown:
      let worktree = FilesFeature.Worktree(mac: phone.studio.id, name: "main", path: "/app")
      await phone.send(.projects(.filesTapped(worktree)))
    case .projectFiles: await phone.send(.projects(.files(.dismiss)))
    case .notificationSettings:
      await phone.send(.projects(.push(.settingsShown(isShown ? phone.studio.id : nil))))
    case .addingMac where isShown: await phone.send(.projects(.addMacTapped))
    case .addingMac: await phone.send(.addingMacChanged(false))
    }
  }

  private func offer(_ kind: AlertKind) {
    let isReportedOffScreen = !isOnScreen && [.newTabFailure, .closeTabFailure].contains(kind)
    if isReportedOffScreen { return }
    waiting.append(kind)
    present()
  }

  private func present() {
    guard shown == nil, !isGapOpen, !waiting.isEmpty else { return }
    shown = waiting.removeFirst()
  }

  private func takeBackCloseQuestion() {
    waiting.removeAll { $0 == .closeQuestion }
    if shown == .closeQuestion {
      shown = nil
      isGapOpen = true
    }
  }

  private var brokenPromise: String? {
    if let problem = phone.problems.first { return problem }
    let title = phone.alertTitle
    defer { titleBefore = title }
    if let before = titleBefore, let now = title, before != now {
      return "ReplacedNotDismissed: the alert \"\(before)\" was replaced by \"\(now)\" without a moment of none between"
    }
    if title != shown?.title {
      return "ShownIsTrue: shows \(String(describing: title)), not \(String(describing: shown?.title))"
    }
    let queued = phone.state.projects.alertQueue.waiting.map { String(state: $0.alert.title) }
    if queued != waiting.map(\.title) {
      return "NothingLostNorInvented: waiting \(queued), not \(waiting.map(\.title))"
    }
    if phone.state.projects.alertQueue.isSettling != isGapOpen {
      return "GapAfterEveryAlertThatWentAway: gap is \(phone.state.projects.alertQueue.isSettling), not \(isGapOpen)"
    }
    if shown == nil, !isGapOpen, !waiting.isEmpty {
      return "NeverHeldBackForGood: \(waiting) wait with nothing to wait for"
    }
    return nil
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    let before = (phone.alertTitle, phone.state.projects.alertQueue)
    await phone.send(.projects(.typing(.delegate(.actionAnswered(Self.staleAnswer, .success(.carriedOut))))))
    await phone.send(
      .projects(.typing(.delegate(.actionAnswered(Self.staleAnswer, .failure(TypingActionProblem.interrupted))))))
    let isChanged = before != (phone.alertTitle, phone.state.projects.alertQueue)
    return (2, isChanged ? "LateAnswersChangeNothing: a late answer changed the alerts" : nil)
  }
}
