import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension TypingLockFeatureTests {
  private static let done = KageSSHOutput(exitStatus: 0, output: Data("closed".utf8))

  private static func problem(_ answered: TypingPhone.Answered?) -> TypingActionProblem? {
    guard case .failure(let error) = answered?.result else { return nil }
    return error as? TypingActionProblem
  }

  @Test
  func anActionRunsOnceOverTheTypingConnectionWithoutAnotherFaceIDAndIsAnswered() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
    #expect(phone.typing.endpoints == [phone.studio.endpoint])
    #expect(phone.passesUsed.last == phone.biometrics.passes.first)
    #expect(phone.typing.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.typing.requests == [action.request])
    #expect(phone.answered.isEmpty)
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(try phone.answered.first?.result.get() == Self.done)

    let next = Self.closing(on: phone.studio)
    await phone.type(.run(next))
    #expect(phone.typing.requests == [action.request, next.request])
    #expect(phone.biometrics.asked == 1, "an action asks for Face ID again")
    #expect(phone.problems == [])
  }

  @Test
  func anActionWhileTypingIsLockedAsksForFaceIDAndRunsAfterwards() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    let action = Self.closing(on: phone.mini)
    await phone.type(.run(action))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.biometrics.reasons.last == "Type into sessions on mini.")
    #expect(phone.typing.endpoints.count == 1)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    #expect(phone.typing.requests == [action.request])
    #expect(phone.typing.connection?.endpoint == phone.mini.endpoint)
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    #expect(phone.problems == [])
  }

  @Test
  func anActionWhoseFaceIDFailsIsDroppedAndNeverRunsAfterALaterUnlock() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    let action = Self.closing(on: phone.studio)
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
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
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
    let action = Self.closing(on: phone.mini)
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
    await phone.type(.run(Self.closing(on: phone.studio)))
    await phone.type(.run(Self.closing(on: phone.studio)))
    #expect(Self.problem(phone.answered.last) == .busy, "two actions wait for one connection")
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.type(.typeTapped)
    await phone.type(.run(Self.closing(on: phone.studio)))
    #expect(Self.problem(phone.answered.last) == .busy, "an action waits for a Face ID asked for something else")
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    await phone.type(.run(Self.closing(on: phone.studio)))
    await phone.type(.run(Self.closing(on: phone.studio)))
    #expect(phone.typing.requests.count == 3, "two requests to one Mac don't run side by side")
    await phone.type(.run(Self.closing(on: phone.mini)))
    #expect(Self.problem(phone.answered.last) == .busy)
    let unknown = TypingAction(id: UUID(), mac: UUID(), request: .snapshot)
    await phone.type(.run(unknown))
    #expect(Self.problem(phone.answered.last) == .macUnavailable)
    #expect(phone.answered.count == 5)
    #expect(phone.typing.requests.count == 3)
  }

  @Test
  func anActionCutOffWhileItRunsIsAnsweredAsUnknown() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.typing.end() }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .interrupted)
    #expect(phone.content.lock == .unlocked && phone.content.rest == .paused)
  }

  enum NotMade: CaseIterable {
    case unreachable
    case refused
  }

  @Test(arguments: NotMade.allCases, [true, false])
  func anActionWhoseConnectionIsNotMadeSaysWhyAndThatNothingWasDone(
    _ problem: NotMade, isForTheMacShown: Bool
  ) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(isForTheMacShown ? .first : .mini)
    if !isForTheMacShown { await phone.openTyping() }
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
    if !isForTheMacShown { await phone.after { phone.typing.end() } }
    #expect(phone.typing.connection?.endpoint == phone.studio.endpoint)
    let error = problem == .unreachable ? KageSSHError.unreachable : .notAccepted
    await phone.after { phone.typing.refuse(error) }
    let reason =
      problem == .unreachable
      ? "Kage couldn't reach the Mac."
      : "Typing is off for this device on Studio. To allow it, open Kage on that Mac and choose Settings → "
        + "iPhone & iPad."
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(Self.problem(phone.answered.first) == .notReached(reason))
    #expect(phone.content.lock == .unlocked && phone.biometrics.asked == 1)
    if isForTheMacShown {
      #expect(phone.content.rest == (problem == .unreachable ? .paused : .refused))
    } else {
      #expect(phone.content.rest == nil, "another Mac's failure pauses this one")
      await phone.openTyping()
      #expect(phone.content.isReady, "typing doesn't come back to the session on screen")
    }
    #expect(phone.problems == [])
  }

  /// The Mac ends the session on screen because of the action, before it answers that.
  private func actionThatEndedItsSession() async throws -> (TypingPhone, TypingAction) {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
    await phone.after { phone.typing.endAttach(.ended) }
    return (phone, action)
  }

  @Test
  func anActionThatEndsItsOwnSessionStillGetsItsAnswerWhileTypingRests() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    #expect(
      phone.content == TypingContent(lock: .unlocked, rest: .paused, reason: "The session on the Mac ended."))
    #expect(phone.answered.isEmpty, "answered before the Mac said anything")
    #expect(phone.typing.isInUse && phone.typing.attach == nil)
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(try phone.answered.first?.result.get() == Self.done)
    #expect(phone.typing.isInUse && phone.typing.attach == nil)
    #expect(phone.content.rest == .paused && phone.biometrics.asked == 1)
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
  }

  enum CutOff: CaseIterable {
    case leavingTheApp
    case lockTyping
    case aKeyAfterTheFiveMinutes
    case theMacForgotten
    case theMacStopped
    case theConnectionGone
    case comingBackTooLate

    var leavesTypingUnlocked: Bool { [.theMacForgotten, .theMacStopped, .theConnectionGone].contains(self) }
  }

  @Test(arguments: CutOff.allCases)
  func anActionWhoseSessionEndedIsCutOffAtOnceBy(_ cutOff: CutOff) async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    #expect(phone.answered.isEmpty && phone.typing.isInUse)
    switch cutOff {
    case .leavingTheApp: await phone.send(.scenePhaseChanged(.background))
    case .lockTyping: await phone.type(.lockTapped)
    case .aKeyAfterTheFiveMinutes:
      phone.suspend(for: TypingPhone.fiveMinutes)
      await phone.press("1")
      #expect(phone.biometrics.isAsking)
      await phone.after { phone.biometrics.fail(.cancelled) }
    case .theMacForgotten: await phone.forget()
    case .theMacStopped: await stop(phone.studio, on: phone)
    case .theConnectionGone: await phone.after { phone.typing.end() }
    case .comingBackTooLate:
      phone.suspend(for: TypingPhone.fiveMinutes)
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.active))
    }
    let ofTheAction = phone.answered.filter { $0.action == action.id }
    #expect(ofTheAction.count == 1)
    #expect(Self.problem(ofTheAction.first) == .interrupted)
    #expect(phone.answered.count == (cutOff == .theMacForgotten ? 2 : 1), "only the removal is answered besides")
    #expect(!phone.typing.isInUse)
    #expect(phone.content.lock == (cutOff.leavesTypingUnlocked ? .unlocked : .locked))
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
    #expect(phone.content.lock == .unlocked)
  }

  @Test
  func aNewActionWhileTheLastOneWaitsForItsAnswerUsesTheSameConnection() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.type(.run(Self.closing(on: phone.mini)))
    #expect(Self.problem(phone.answered.first) == .busy)
    let next = Self.closing(on: phone.studio)
    await phone.type(.run(next))
    #expect(phone.biometrics.asked == 1)
    #expect(phone.typing.requests == [action.request, next.request])
    #expect(phone.typing.endpoints.count == 1)
    for _ in 0..<2 { await phone.after { phone.typing.answerRun(.success(Self.done)) } }
    #expect(phone.answered.dropFirst().map(\.action) == [action.id, next.id])
    #expect(phone.problems == [])
  }

  @Test
  func aKeyWhileAnActionWaitsForItsAnswerOpensTheSessionOnScreenAgain() async throws {
    let (phone, action) = try await actionThatEndedItsSession()
    await phone.show(.second)
    #expect(phone.typing.attach?.session == phone.session(.second))
    await phone.after { phone.typing.openAttach() }
    await phone.press("1")
    #expect(phone.typing.written == [.init(session: phone.session(.second), mac: phone.studio.endpoint, text: "1")])
    await phone.after { phone.typing.answerRun(.success(Self.done)) }
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(phone.typing.endpoints.count == 1 && phone.biometrics.asked == 1)
    #expect(phone.problems == [])
  }
}
