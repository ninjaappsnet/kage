import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// What was cut off without an answer never reaches the Mac afterwards, whichever way the cancel came to nothing.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingCutOffTests {
  enum Sent: CaseIterable {
    case allowance
    case message
    case closeTab
    case fit
    case merge
    case markAllAsRead

    private static let madeUpAllowance = ClaudeRequestAnswer(request: UUID(), tap: UUID(), decision: .allow)
    private static let madeUpMessage = DeviceSayMessage(id: UUID(), conversation: "made-up", text: "hello")
    private static let tab = UUID()
    private static let session = MacSnapshot.session(MacSnapshot.firstTab)
    static let otherProject = DeviceGateRequest.readNotifications(worktreeID: "/site", notificationID: nil)

    private var request: DeviceGateRequest {
      switch self {
      case .allowance: .answer(session: Self.session)
      case .message: .say(session: Self.session)
      case .closeTab: .closeTab(worktreeID: "/app", tabID: Self.tab)
      case .fit: .fit(session: Self.session, rows: 40, columns: 50)
      case .merge: .pullRequest(worktreeID: "/app", number: 7, .merge)
      case .markAllAsRead: .readNotifications(worktreeID: "/app", notificationID: nil)
      }
    }

    func action(on mac: PairedMac) -> TypingAction {
      TypingAction(
        id: UUID(), mac: mac.id, request: request, further: self == .markAllAsRead ? [Self.otherProject] : [],
        message: self == .message ? Self.madeUpMessage : nil,
        answer: self == .allowance ? Self.madeUpAllowance : nil)
    }

    var first: RequestsOnTheirWay.Sent {
      switch self {
      case .allowance: .answer(Self.madeUpAllowance)
      case .message: .message(Self.madeUpMessage)
      case .closeTab, .fit, .merge, .markAllAsRead: .request(request)
      }
    }

    var whole: [RequestsOnTheirWay.Sent] {
      self == .markAllAsRead ? [first, .request(Self.otherProject)] : [first]
    }
  }

  enum Start: CaseIterable {
    case byTheTap
    case byTheConnectionThatOpens
    case afterTypingsOwnFaceID
  }

  enum Cut: CaseIterable {
    case typingLocked
    case appLeft
    case fiveMinutesOver
    case macForgotten
    case macStopped
  }

  enum Way: CaseIterable {
    case beforeItsEffectBegan
    case whileItsChannelOpens
  }

  struct Row: CustomTestStringConvertible, Sendable {
    var sent: Sent
    var start: Start
    var cut: Cut
    var way: Way

    var testDescription: String { "\(sent), \(start), \(cut), \(way)" }
  }

  nonisolated static let allowances = Way.allCases.flatMap { way in
    Start.allCases.flatMap { start in
      Cut.allCases.map { Row(sent: .allowance, start: start, cut: $0, way: way) }
    }
  }

  nonisolated static let otherActions = Way.allCases.flatMap { way in
    Sent.allCases.filter { $0 != .allowance }.map { Row(sent: $0, start: .byTheTap, cut: .typingLocked, way: way) }
  }

  @Test(.timeLimit(.minutes(1)), arguments: allowances)
  func anAllowanceThatWasCutOffNeverReachesTheMac(_ row: Row) async throws { try await cutOff(row) }

  @Test(.timeLimit(.minutes(1)), arguments: otherActions)
  func anActionThatWasCutOffNeverReachesTheMac(_ row: Row) async throws { try await cutOff(row) }

  private func cutOff(_ row: Row) async throws {
    let phone = try TypingPhone()
    let action = row.sent.action(on: phone.studio)
    await phone.arrive()
    if row.cut == .macStopped { await phone.dropTheViewConnection() }
    await phone.prepare(row.start, action)
    let earlier = phone.onTheirWay.heard.count
    if row.way == .whileItsChannelOpens { phone.onTheirWay.hold() }
    try await phone.start(row.start, action)
    #expect(phone.typingState.running.contains { $0.id == action.id }, "it hadn't begun")
    if row.way == .whileItsChannelOpens {
      await phone.settle()
      #expect(phone.onTheirWay.held == [row.sent.first])
    }
    phone.cut(row.cut)
    #expect(phone.typingState.running.isEmpty, "it wasn't cut off")
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    #expect(phone.onTheirWay.heard.dropFirst(earlier).isEmpty, "the Mac heard what was cut off")
    #expect(phone.problems(of: action) == [.interrupted])
  }

  @Test(.timeLimit(.minutes(1)))
  func theSecondRequestOfAnActionThatWasCutOffAfterItsFirstNeverReachesTheMac() async throws {
    let phone = try TypingPhone()
    let action = Sent.markAllAsRead.action(on: phone.studio)
    await phone.arrive()
    await phone.prepare(.byTheTap, action)
    let earlier = phone.onTheirWay.heard.count
    await phone.type(.run(action))
    phone.typing.answerRun(.success(.carriedOut))
    phone.cut(.typingLocked)
    await phone.settle()
    #expect(phone.onTheirWay.heard.dropFirst(earlier) == [Sent.markAllAsRead.first])
    #expect(phone.problems(of: action) == [.interrupted])
  }

  @Test(.timeLimit(.minutes(1)), arguments: Way.allCases)
  func ofTwoActionsTheAnsweredOneCountsAndTheOtherOneNeverReachesTheMac(_ way: Way) async throws {
    let phone = try TypingPhone()
    let (answered, cut) = (Sent.fit.action(on: phone.studio), Sent.allowance.action(on: phone.studio))
    await phone.arrive()
    await phone.prepare(.byTheTap, answered)
    let earlier = phone.onTheirWay.heard.count
    await phone.type(.run(answered))
    if way == .whileItsChannelOpens { phone.onTheirWay.hold() }
    phone.store.send(.projects(.typing(.run(cut))))
    if way == .whileItsChannelOpens { await phone.settle() }
    phone.store.send(.projects(.typing(.actionDone(answered.id, .success(.carriedOut)))))
    phone.cut(.typingLocked)
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    #expect(phone.onTheirWay.heard.dropFirst(earlier) == [Sent.fit.first])
    #expect(phone.problems(of: answered) == [nil] && phone.problems(of: cut) == [.interrupted])
  }

  @Test(.timeLimit(.minutes(1)), arguments: Sent.allCases)
  func whatIsNotCutOffReachesTheMacExactlyOnce(_ sent: Sent) async throws {
    let phone = try TypingPhone()
    let action = sent.action(on: phone.studio)
    await phone.arrive()
    await phone.prepare(.byTheTap, action)
    let earlier = phone.onTheirWay.heard.count
    phone.onTheirWay.hold()
    try await phone.start(.byTheTap, action)
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    for _ in sent.whole { await phone.after { phone.typing.answerRun(.success(.carriedOut)) } }
    #expect(phone.onTheirWay.heard.dropFirst(earlier) == sent.whole[...])
    #expect(phone.problems(of: action) == [nil])
  }
}

extension TypingPhone {
  /// The view connection to Studio dropped, and the next one is on its way.
  fileprivate func dropTheViewConnection() async {
    await after { view(studio).end() }
    await waitForConnections(.seconds(5))
  }

  /// Everything up to the step that starts the action.
  fileprivate func prepare(_ start: TypingCutOffTests.Start, _ action: TypingAction) async {
    switch start {
    case .byTheTap:
      let earlier = TypingLockFeatureTests.closing(on: studio)
      await type(.run(earlier))
      await after { typing.accept() }
      await after { typing.answerRun(.success(.carriedOut)) }
    case .byTheConnectionThatOpens: await type(.run(action))
    case .afterTypingsOwnFaceID:
      await type(.lockTapped)
      await type(.run(action))
      await after { biometrics.succeed() }
    }
  }

  /// Returns in the turn in which the action was started, before its effect has begun.
  fileprivate func start(_ start: TypingCutOffTests.Start, _ action: TypingAction) async throws {
    guard start != .byTheTap else {
      store.send(.projects(.typing(.run(action))))
      return
    }
    typing.accept()
    for _ in 0..<100 where typingState.running.isEmpty { await Task.yield() }
  }

  fileprivate func cut(_ cut: TypingCutOffTests.Cut) {
    switch cut {
    case .typingLocked: store.send(.projects(.typing(.lockTapped)))
    case .appLeft: store.send(.scenePhaseChanged(.background))
    case .fiveMinutesOver:
      suspend(for: Self.fiveMinutes)
      store.send(.projects(.typing(.used)))
    case .macForgotten: store.send(.projects(.forgetFinished(studio.id, .success(()))))
    case .macStopped:
      let attempt = state.projects.macs[id: studio.id]?.generation ?? 0
      store.send(.projects(.macs(.element(id: studio.id, action: .notOpened(attempt, KageSSHError.notAccepted)))))
    }
  }

  /// One for each time the action was answered, nil for a success.
  fileprivate func problems(of action: TypingAction) -> [TypingActionProblem?] {
    answered.filter { $0.action == action.id }.map { answer in
      guard case .failure(let error) = answer.result else { return nil }
      return error as? TypingActionProblem
    }
  }
}
