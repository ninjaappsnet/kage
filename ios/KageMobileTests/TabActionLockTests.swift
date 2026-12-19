import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TabActionLockTests {
  @MainActor
  enum Action: CaseIterable {
    case new
    case start
    case close

    var snapshot: MacSnapshot { self == .start ? StartTabTests.notRunning : .studio() }

    func prepare(_ phone: TypingPhone) async {
      await phone.arrive(studio: snapshot)
      if self == .start { await phone.show(.first, live: false) }
    }

    func prepareLocked(_ phone: TypingPhone) async {
      await prepare(phone)
      await phone.type(.lockTapped)
    }

    func tap(_ phone: TypingPhone) async {
      switch self {
      case .new: await phone.tapNewTab(.shell)
      case .start: await phone.tap(.startTapped(phone.firstTab))
      case .close:
        await phone.tap(.closeTapped(phone.firstTab))
        await phone.answerQuestion(toClose: phone.firstTab)
      }
    }

    func isShown(_ phone: TypingPhone, as reason: String) -> Bool {
      switch self {
      case .new, .close: phone.alertMessage == reason
      case .start: phone.startContent()?.phase == .failed(reason)
      }
    }
  }

  private static let notUnlocked = TypingActionProblem.notConfirmed.errorDescription ?? ""

  @Test(.timeLimit(.minutes(2)), arguments: Action.allCases)
  func everyTabActionRunsWithTheFaceIDThatOpenedTheApp(action: Action) async throws {
    let phone = try TypingPhone()
    await action.prepare(phone)
    await action.tap(phone)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests.count == 1)
    #expect(phone.biometrics.asked == 1)
    #expect(phone.problems == [])
  }

  @Test(.timeLimit(.minutes(2)), arguments: Action.allCases)
  func withTypingLockedEveryTabActionAsksFaceIDFirstAndSendsNothingUntilItSucceeds(action: Action) async throws {
    let phone = try TypingPhone()
    await action.prepareLocked(phone)
    #expect(phone.typingState.lock == .locked)
    await action.tap(phone)
    #expect(phone.content.lock == .asking)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.requests == [])
    #expect(phone.typing.connection == nil, "connected before Face ID")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.requests.count == 1)
    #expect(phone.problems == [])
  }

  @Test(.timeLimit(.minutes(2)), arguments: Action.allCases)
  func aTabActionWhoseFaceIDFailsIsDroppedSaysSoAndIsNotSentByALaterUnlock(action: Action) async throws {
    let phone = try TypingPhone()
    await action.prepareLocked(phone)
    await action.tap(phone)
    await phone.after { phone.biometrics.fail(.cancelled) }
    await phone.waitForAlerts()
    #expect(action.isShown(phone, as: Self.notUnlocked), "\(String(describing: phone.alertMessage))")
    #expect(phone.requests == [])
    #expect(phone.typing.connection == nil)
    await phone.dismissAlert()
    await phone.show(.second, live: false)
    await phone.type(.typeTapped)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.waitForConnections(.seconds(60))
    #expect(phone.requests == [], "a dropped tab action was sent after a later unlock")
  }

  @Test(.timeLimit(.minutes(2)), arguments: Action.allCases)
  func aTabActionTheAppIsLeftWhileItWaitsIsDroppedAndNeverSentOnReturn(action: Action) async throws {
    let phone = try TypingPhone()
    await action.prepareLocked(phone)
    await action.tap(phone)
    await phone.send(.scenePhaseChanged(.inactive))
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.biometrics.isAsking == false)
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == [])
    for view in phone.views.values { await phone.after { view.end() } }
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    await phone.connectViews()
    await phone.show(.second)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [])
    #expect(phone.state.projects.alert == nil, "an answer after leaving is shown")
  }

  @Test(.timeLimit(.minutes(2)), arguments: Action.allCases)
  func aFaceIDAnswerOfAnEarlierAttemptRunsNothing(action: Action) async throws {
    let phone = try TypingPhone()
    await action.prepareLocked(phone)
    await action.tap(phone)
    let earlier = phone.typingState.attempt
    await phone.type(.lockTapped)
    await phone.waitForAlerts()
    await phone.dismissAlert()
    await action.tap(phone)
    #expect(phone.typingState.attempt == earlier + 1)
    let late = TypingLockFeature.FaceIDAnswer(attempt: earlier, result: .success(ScriptedBiometrics.pass()))
    await phone.type(.faceIDAnswered(late))
    #expect(phone.content.lock == .asking)
    #expect(phone.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [])
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    #expect(phone.requests.count == 1, "only the second tap's action runs")
  }
}
