import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension TypingLockFeatureTests {
  private static func close(on mac: PairedMac) -> TypingAction {
    TypingAction(id: UUID(), mac: mac.id, request: .closeTab(worktreeID: "/app", tabID: UUID()))
  }

  private static let done = KageSSHOutput(exitStatus: 0, output: Data("closed".utf8))

  private static func problem(_ answered: TypingPhone.Answered?) -> TypingActionProblem? {
    guard case .failure(let error) = answered?.result else { return nil }
    return error as? TypingActionProblem
  }

  @Test
  func anActionAsksForItsOwnFaceIDRunsOnceOverTheTypingConnectionAndIsAnswered() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let action = Self.close(on: phone.studio)
    await phone.type(.run(action))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.biometrics.reasons.last == "Type into sessions on Studio.")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.typing.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.typing.requests == [action.request])
    #expect(phone.answered.isEmpty)
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(try phone.answered.first?.result.get() == Self.done)

    let next = Self.close(on: phone.studio)
    await phone.type(.run(next))
    #expect(phone.typing.requests == [action.request, next.request], "asks again while typing is unlocked")
    #expect(phone.biometrics.asked == 2)
    #expect(phone.problems == [])
  }

  @Test
  func anActionWhoseFaceIDFailsIsDroppedAndNeverRunsAfterALaterUnlock() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    let action = Self.close(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.biometrics.fail(.cancelled) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .notConfirmed)
    await phone.unlock()
    #expect(phone.content.isReady)
    #expect(phone.typing.requests == [])
    #expect(phone.answered.count == 1)
  }

  @Test
  func anActionThatStillWaitsForItsConnectionWhenTheAppIsLeftIsDropped() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    let action = Self.close(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.biometrics.succeed() }
    await phone.send(.scenePhaseChanged(.background))
    #expect(Self.problem(phone.answered.first) == .notConfirmed)
    await phone.after { phone.typing.end() }
    await phone.arrive()
    await phone.unlock()
    #expect(phone.typing.requests == [])
    #expect(phone.answered.count == 1)
    #expect(phone.problems == [])
  }

  @Test
  func anActionOnAnotherMacMovesTheConnectionThereAndTypingComesBackAfterwards() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let action = Self.close(on: phone.mini)
    await phone.type(.run(action))
    #expect(phone.typing.requests == [], "the request went to the wrong Mac")
    await phone.after { phone.typing.end() }
    #expect(phone.typing.connection?.endpoint == phone.mini.endpoint)
    await phone.after { phone.typing.accept() }
    #expect(phone.typing.requests == [action.request])
    #expect(phone.typing.attach == nil)
    await phone.press("not for mini")
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    await phone.after { phone.typing.end() }
    await phone.openTyping()
    await phone.press("1")
    #expect(phone.typing.written == [.init(session: phone.session(.first), mac: phone.studio.endpoint, text: "1")])
    #expect(phone.problems == [])
  }

  @Test
  func anActionThatCannotRunIsAnsweredAtOnce() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.unlockTapped)
    await phone.type(.run(Self.close(on: phone.studio)))
    #expect(Self.problem(phone.answered.last) == .busy)
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    await phone.type(.run(Self.close(on: phone.studio)))
    await phone.type(.run(Self.close(on: phone.studio)))
    #expect(phone.typing.requests.count == 2, "two requests to one Mac run side by side")
    await phone.type(.run(Self.close(on: phone.mini)))
    #expect(Self.problem(phone.answered.last) == .busy)
    let unknown = TypingAction(id: UUID(), mac: UUID(), request: .snapshot)
    await phone.type(.run(unknown))
    #expect(Self.problem(phone.answered.last) == .macUnavailable)
    #expect(phone.answered.count == 3)
    #expect(phone.typing.requests.count == 2)
  }

  @Test
  func anActionCutOffWhileItRunsIsAnsweredAsUnknown() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let action = Self.close(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.typing.end() }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .interrupted)
    #expect(phone.content.lock == .locked)
  }

  /// The Mac ends the session on screen because of the action, before it answers that.
  private func actionThatEndedItsSession() async throws -> (TypingPhone, TypingAction) {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let action = Self.close(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.typing.endAttach(.ended) }
    return (phone, action)
  }

  @Test
  func anActionThatEndsItsOwnSessionStillGetsItsAnswerWhileTypingIsLocked() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    #expect(phone.content.lock == .locked && phone.content.reason == "The session on the Mac ended.")
    #expect(phone.answered.isEmpty, "answered before the Mac said anything")
    #expect(phone.typing.isInUse && phone.typing.attach == nil)
    await phone.press("1")
    #expect(phone.typing.written.isEmpty)

    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(try phone.answered.first?.result.get() == Self.done)
    #expect(!phone.typing.isInUse, "a connection nothing needs stays open")
    #expect(phone.content.lock == .locked && phone.biometrics.asked == 2)
    #expect(phone.problems == [])
  }

  @Test
  func anActionWhoseSessionEndedAndWhoseAnswerNeverComesIsGivenUp() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.wait(TypingPhone.fiveMinutes - .seconds(1))
    #expect(phone.answered.isEmpty && phone.typing.isInUse)
    await phone.wait(.seconds(1))
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .interrupted)
    #expect(!phone.typing.isInUse)
    #expect(phone.problems == [])
  }

  @Test
  func anActionWhoseSessionEndedIsGivenUpWhenTheMacsTimeToAnswerIsOver() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    #expect(phone.answered.isEmpty)
    await phone.after { phone.typing.answerRun(.failure(KageSSHError.closed)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .interrupted)
    #expect(!phone.typing.isInUse)
  }

  enum CutOff: CaseIterable {
    case leavingTheApp
    case aFailedFaceID
    case theMacForgotten
    case theMacStopped
    case theConnectionGone
    case comingBackTooLate
  }

  @Test(arguments: CutOff.allCases)
  func anActionWhoseSessionEndedIsCutOffAtOnceBy(_ cutOff: CutOff) async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    #expect(phone.answered.isEmpty && phone.typing.isInUse)
    switch cutOff {
    case .leavingTheApp: await phone.send(.scenePhaseChanged(.background))
    case .aFailedFaceID:
      await phone.type(.unlockTapped)
      #expect(phone.answered.isEmpty && phone.typing.isInUse)
      await phone.after { phone.biometrics.fail(.cancelled) }
    case .theMacForgotten:
      await phone.send(.projects(.forgetTapped(phone.studio.id)))
      await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    case .theMacStopped: await stop(phone.studio, on: phone)
    case .theConnectionGone: await phone.after { phone.typing.end() }
    case .comingBackTooLate:
      phone.suspend(for: TypingPhone.fiveMinutes)
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.active))
    }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .interrupted)
    #expect(!phone.typing.isInUse)
    #expect(phone.content.lock == .locked)
  }

  private func stop(_ mac: PairedMac, on phone: TypingPhone) async {
    await phone.after { phone.view(mac).end() }
    await phone.waitForConnections(.seconds(1))
    await phone.after { phone.view(mac).refuse(KageSSHError.hostIdentityChanged) }
  }

  @Test
  func anActionWhoseSessionEndedGetsItsAnswerThoughAnotherMacIsShownAndStops() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.show(.mini)
    await stop(phone.mini, on: phone)
    #expect(phone.answered.isEmpty && phone.typing.isInUse)
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(try phone.answered.first?.result.get() == Self.done)
    #expect(!phone.typing.isInUse)
  }

  @Test
  func aNewActionWhileTheLastOneWaitsForItsAnswerNeedsFaceIDAndUsesTheSameConnection() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.type(.run(Self.close(on: phone.mini)))
    #expect(Self.problem(phone.answered.first) == .busy)
    let next = Self.close(on: phone.studio)
    await phone.type(.run(next))
    #expect(phone.biometrics.asked == 3)
    #expect(phone.typing.requests == [action.request], "ran without Face ID")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.typing.requests == [action.request, next.request])
    #expect(phone.typing.endpoints.count == 1)
    for _ in 0..<2 { await phone.after { phone.typing.answerRun(.success(Self.done)) } }
    #expect(phone.answered.dropFirst().map(\.action) == [action.id, next.id])
    #expect(phone.problems == [])
  }

  @Test
  func anAnswerThatComesWhileFaceIDIsAskedAgainClosesTheConnectionAndTheUnlockMakesItsOwn() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.show(.second)
    await phone.type(.unlockTapped)
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(try phone.answered.map { try $0.result.get() } == [Self.done], "\(action)")
    #expect(phone.content.lock == .asking)
    #expect(!phone.typing.isInUse)
    await phone.after { phone.typing.end() }
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    await phone.press("1")
    #expect(phone.typing.written == [.init(session: phone.session(.second), mac: phone.studio.endpoint, text: "1")])
    #expect(phone.problems == [])
  }
}
