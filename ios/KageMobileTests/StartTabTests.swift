import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct StartTabTests {
  static let notRunning = MacSnapshot.studio(firstRuns: false)
  static let running = MacSnapshot.studio()
  static let startRequest = DeviceGateRequest.startTab(
    worktreeID: "/app", tabID: UUID(uuidString: MacSnapshot.firstTab) ?? UUID())

  static func opened(_ snapshot: MacSnapshot = notRunning) async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arrive(studio: snapshot)
    await phone.show(.first, live: false)
    return phone
  }

  static func starting(_ phone: TypingPhone) async {
    await phone.tap(.startTapped(phone.firstTab))
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabWithoutARunningSessionOffersStartAndNothingIsSentUntilItIsTapped() async throws {
    let phone = try await Self.opened()
    #expect(phone.startContent() == TabStartContent(macName: "Studio", phase: .offered))
    #expect(phone.view(phone.studio).channels.isEmpty)
    for _ in 0..<6 { await phone.refresh(studio: Self.notRunning) }
    #expect(phone.biometrics.asked == 1)
    #expect(phone.requests == [])
    #expect(phone.startContent()?.phase == .offered)
    #expect(phone.typing.connection == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func startAsksFaceIDStartsTheTabOnTheMacAndWatchesItOnlyOnceASnapshotAfterTheAnswerSaysItRuns() async throws {
    let phone = try await Self.opened()
    await phone.tap(.startTapped(phone.firstTab))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.requests == [])
    #expect(phone.startContent()?.phase == .starting)
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [Self.startRequest])
    #expect(phone.startContent()?.phase == .starting)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.startContent()?.phase == .starting, "settled before a snapshot fetched after the answer")
    #expect(phone.view(phone.studio).channels.isEmpty)
    await phone.refresh(studio: Self.running)
    #expect(phone.startContent() == nil)
    #expect(phone.view(phone.studio).channels.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(phone.requests.count == 1)
    #expect(phone.problems == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func aSnapshotThatWasAskedForBeforeTheMacAnsweredDoesNotSettleTheStart() async throws {
    let phone = try await Self.opened()
    for _ in 0..<3 where phone.view(phone.studio).asksInFlight == 0 { await phone.waitForConnections(.seconds(5)) }
    try #require(phone.view(phone.studio).asksInFlight == 1)
    await Self.starting(phone)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.after { phone.view(phone.studio).answer(.success(Self.notRunning.answer)) }
    #expect(phone.startContent()?.phase == .starting, "failed on a snapshot from before the answer")
    await phone.refresh(studio: Self.running)
    #expect(phone.startContent() == nil)
    #expect(phone.view(phone.studio).channels.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabThatStillHasNoSessionInTheNextSnapshotFailsAndRetryAsksAgainOnlyWhenTapped() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.refresh(studio: Self.notRunning)
    #expect(phone.startContent()?.phase == .failed("The tab didn't start on Studio."))
    for _ in 0..<4 { await phone.refresh(studio: Self.notRunning) }
    #expect(phone.requests.count == 1, "asked again without a tap")
    #expect(phone.startContent()?.phase == .failed("The tab didn't start on Studio."))

    await phone.tap(.startTapped(phone.firstTab))
    #expect(phone.biometrics.asked == 2, "Face ID was asked again while typing was unlocked")
    #expect(phone.requests == [Self.startRequest, Self.startRequest])
    #expect(phone.startContent()?.phase == .starting)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.refresh(studio: Self.running)
    #expect(phone.startContent() == nil)
    #expect(phone.view(phone.studio).channels.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aStartTheMacRefusesShowsItsReasonWithRetryAndNothingIsSentAgainByItself() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.after { phone.typing.answerRun(.success(.failed("The tab's session didn't start."))) }
    #expect(phone.startContent()?.phase == .failed("The tab's session didn't start."))
    for _ in 0..<4 { await phone.refresh(studio: Self.notRunning) }
    #expect(phone.requests.count == 1)
    #expect(phone.startContent()?.phase == .failed("The tab's session didn't start."))
    await phone.tap(.startTapped(phone.firstTab))
    #expect(phone.requests.count == 2)
    #expect(phone.startContent()?.phase == .starting)
    await phone.waitForConnections(.seconds(60))
    #expect(phone.requests.count == 2, "asked again over time without a tap")
  }

  enum Reached: String, CaseIterable, Sendable {
    case sending
    case answered
    case failed
  }

  enum Drop: String, CaseIterable, Sendable {
    case ended
    case silent
  }

  @Test(.timeLimit(.minutes(2)), arguments: Reached.allCases, Drop.allCases)
  func aViewConnectionThatDropsAndReturnsKeepsTheStartAsItWasAndSendsNothingAgain(
    reached: Reached, drop: Drop
  ) async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    switch reached {
    case .sending: break
    case .answered: await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    case .failed: await phone.after { phone.typing.answerRun(.success(.failed("The tab's session didn't start."))) }
    }
    switch drop {
    case .ended: await phone.after { phone.view(phone.studio).end() }
    case .silent:
      await phone.waitForConnections(.seconds(60))
      #expect(phone.view(phone.studio).isToldToClose, "a silent connection was not given up")
      #expect(phone.view(phone.studio).problems == [], "connected again before the old connection had closed")
    }
    #expect(phone.startContent() == nil, "shown as startable while the Mac is not connected")
    await phone.viewReturns(studio: Self.notRunning)
    #expect(phone.requests == [Self.startRequest], "sent again without a tap")
    switch reached {
    case .sending:
      #expect(phone.startContent()?.phase == .starting)
      await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
      #expect(phone.startContent()?.phase == .starting)
      await phone.refresh(studio: Self.running)
      #expect(phone.startContent() == nil)
    case .answered: #expect(phone.startContent()?.phase == .failed("The tab didn't start on Studio."))
    case .failed: #expect(phone.startContent()?.phase == .failed("The tab's session didn't start."))
    }
    #expect(phone.requests.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func theNoticeSaysStartingUntilASnapshotAfterTheAnswerShowsItDidNotRunThenGivesTheReason() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    for _ in 0..<2 {
      #expect(phone.startContent()?.phase == .starting)
      await phone.waitForConnections(.seconds(5))
    }
    #expect(phone.view(phone.studio).asksInFlight == 1)
    #expect(phone.startContent()?.phase == .starting)
    await phone.after { phone.view(phone.studio).answer(.success(Self.notRunning.answer)) }
    #expect(phone.startContent()?.phase == .failed("The tab didn't start on Studio."))
  }

  @Test(.timeLimit(.minutes(2)))
  func aStartWhoseMacStaysSilentNeverShowsOfferedOrFailedAndTheMacsOwnNoticeTakesOver() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    var shown: [TabStartContent.Phase?] = []
    for _ in 0..<12 {
      await phone.waitForConnections(.seconds(5))
      shown.append(phone.startContent()?.phase)
    }
    #expect(shown.compactMap(\.self).allSatisfy { $0 == .starting }, "\(shown)")
    #expect(shown.last == .some(nil), "\(shown)")
    let mac = try #require(phone.state.projects.macs[id: phone.studio.id])
    #expect(mac.phase == .waiting)
    #expect(SessionContent(mac).notice != nil)
    #expect(phone.requests == [Self.startRequest])
  }

  @Test(.timeLimit(.minutes(2)))
  func aTapOnStartWhileItsRequestIsOnItsWayAsksNothingMore() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.tap(.startTapped(phone.firstTab))
    await phone.tap(.startTapped(phone.firstTab))
    #expect(phone.requests == [Self.startRequest])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.tap(.startTapped(phone.firstTab))
    #expect(phone.requests == [Self.startRequest])
  }

  @Test(.timeLimit(.minutes(2)))
  func anAnswerThatArrivesAfterAnotherTabWasOpenedChangesNothingThatIsShown() async throws {
    let phone = try await Self.opened()
    await Self.starting(phone)
    await phone.show(.second)
    let shown = phone.view(phone.studio).channels.map(\.session)
    #expect(shown == [MacSnapshot.session(MacSnapshot.secondTab)])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.refresh(studio: Self.running)
    #expect(phone.state.projects.openTab == phone.tab(.second))
    #expect(phone.view(phone.studio).channels.map(\.session) == shown)
    #expect(phone.startContent() == nil)
    #expect(phone.state.projects.macs[id: phone.studio.id]?.viewed == .tab(MacSnapshot.secondTab))
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func aStartTheAppWasLeftWhileItWaitedOrRanIsNotShownAsStartingAndNothingIsSentOnReturn(
    wasSent: Bool
  ) async throws {
    let phone = try await Self.opened()
    await phone.tap(.startTapped(phone.firstTab))
    await phone.after { phone.biometrics.succeed() }
    if wasSent { await phone.after { phone.typing.accept() } }
    #expect(phone.requests.count == (wasSent ? 1 : 0))
    await phone.send(.scenePhaseChanged(.inactive))
    await phone.send(.scenePhaseChanged(.background))
    await phone.after { phone.typing.end() }
    for view in phone.views.values { await phone.after { view.end() } }
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.view(phone.studio).accept() }
    await phone.after { phone.view(phone.studio).answer(.success(Self.notRunning.answer)) }
    #expect(phone.startContent()?.phase == .offered)
    #expect(phone.requests.count == (wasSent ? 1 : 0), "sent after coming back")
    #expect(phone.typing.connection == nil)
    await phone.refresh(studio: Self.running)
    #expect(phone.startContent() == nil)
  }
}
