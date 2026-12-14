import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingLockFeatureTests {
  private static let instant = Duration.milliseconds(1)

  @Test
  func unlockingAsksForFaceIDAndThenAttachesOverAConnectionOfItsOwn() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.sizeChanged(TerminalSize(rows: 40, columns: 60)))
    #expect(phone.content == TypingContent(lock: .locked, isReady: false, reason: nil))
    #expect(phone.biometrics.asked == 1)

    await phone.type(.unlockTapped)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.biometrics.reasons.last == "Type into sessions on Studio.")
    #expect(phone.content.lock == .asking)
    #expect(phone.typing.endpoints.isEmpty, "connects before Face ID")

    await phone.after { phone.biometrics.succeed() }
    #expect(phone.content.lock == .unlocked)
    #expect(phone.typing.endpoints == [phone.studio.endpoint])
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    #expect(phone.typing.attach == nil)
    await phone.after { phone.typing.accept() }
    let attach = try #require(phone.typing.attach)
    #expect(attach.session == phone.session(.first))
    #expect(attach.sizes == [TerminalSize(rows: 40, columns: 60)])
    #expect(!phone.content.isReady)
    #expect(phone.content.reason == "Opening the session for typing…")
    await phone.after { phone.typing.openAttach() }
    #expect(phone.content == TypingContent(lock: .unlocked, isReady: true, reason: nil))

    await phone.type(phone.made(.paste("yes", pressesReturn: true)))
    #expect(phone.typing.written == [.init(session: phone.session(.first), mac: phone.studio.endpoint, text: "yes\r")])
    #expect(phone.problems == [])
  }

  @Test
  func inputIsDroppedAndNeverKeptUntilTypingIsUnlockedTheSessionIsOpenAndItsScreenIsLive() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first, live: false)
    await phone.press("locked")
    await phone.type(.unlockTapped)
    await phone.press("asking")
    await phone.after { phone.biometrics.succeed() }
    await phone.press("connecting")
    await phone.after { phone.typing.accept() }
    await phone.press("attaching")
    await phone.after { phone.typing.openAttach() }
    #expect(!phone.content.isReady)
    #expect(phone.content.reason == "The screen isn't live, so nothing is sent.")
    await phone.press("not live")
    #expect(phone.typing.texts == [])
    await phone.after { phone.view(phone.studio).send(.screen("question")) }
    #expect(phone.content.isReady)
    await phone.press("1")
    #expect(phone.typing.texts == ["1"])

    await phone.after { phone.view(phone.studio).failChannel() }
    await phone.press("gone")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.content.lock == .unlocked)
    #expect(phone.problems == [])
  }

  @Test
  func whoeverTypesLearnsWhetherTheInputWasHandedToTheSession() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    #expect(!phone.controls.input(.paste("draft", pressesReturn: true)))
    await phone.unlock()
    #expect(phone.controls.input(.paste("draft", pressesReturn: true)))
    await phone.settle()
    #expect(phone.typing.texts == ["draft\r"])
    #expect(!phone.controls.input(.paste("", pressesReturn: false)), "nothing was sent")
  }

  @Test(arguments: [
    (BiometricsProblem.cancelled, nil),
    (.notRecognized, "Kage couldn't confirm it's you. Try again."),
    (
      .lockedOut,
      "Face ID or Touch ID is off after too many tries. Lock this device, unlock it with its passcode, then try again."
    ),
  ])
  func withoutFaceIDTypingStaysLockedAndNothingConnects(problem: BiometricsProblem, reason: String?) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.unlockTapped)
    #expect(phone.biometrics.isAsking)
    await phone.after { phone.biometrics.fail(problem) }
    #expect(phone.content == TypingContent(lock: .locked, isReady: false, reason: reason))
    #expect(phone.typing.endpoints.isEmpty)
    await phone.wait(TypingPhone.fiveMinutes)
    #expect(phone.biometrics.asked == 2, "asks again by itself")
    await phone.type(.unlockTapped)
    #expect(phone.biometrics.asked == 3)
  }

  @Test
  func typingLocks5MinutesAfterTheLastInput() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    await phone.wait(TypingPhone.fiveMinutes - Self.instant)
    await phone.press("1")
    await phone.wait(TypingPhone.fiveMinutes - Self.instant)
    #expect(phone.content.isReady)
    #expect(phone.typing.isInUse)

    await phone.wait(Self.instant)
    #expect(
      phone.content
        == TypingContent(lock: .locked, isReady: false, reason: "Typing locked after 5 minutes without input."))
    #expect(phone.typing.connection?.isToldToClose == true, "the typing connection stays open")
    await phone.press("2")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.view(phone.studio).channels.count == 1, "the tab isn't watched any more")
    #expect(phone.problems == [])
  }

  @Test
  func afterASuspensionTheLimitHoldsThoughNoTimerRan() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    phone.suspend(for: TypingPhone.fiveMinutes)
    await phone.press("1")
    #expect(phone.content.lock == .locked)
    #expect(phone.typing.texts == [])
    await phone.after { phone.typing.end() }

    await phone.unlock()
    phone.suspend(for: TypingPhone.fiveMinutes)
    await phone.send(.scenePhaseChanged(.inactive))
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.content.lock == .locked)
    #expect(phone.typing.connection?.isToldToClose == true)
  }

  @Test
  func leavingTheScreenLocksTypingAndClosesItsConnection() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let pass = try #require(phone.biometrics.passes.last)
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.content.lock == .locked)
    #expect(phone.typing.connection?.isToldToClose == true)
    #expect(phone.typingState.pass == nil)
    #expect(pass.isDropped)
    await phone.after { phone.typing.end() }

    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.content.lock == .locked, "opening the app unlocks typing")
    #expect(phone.typing.endpoints.count == 1)
    #expect(phone.problems == [])
  }

  @Test(arguments: [true, false])
  func theFaceIDPromptItselfMakesTheAppInactiveAndThatLocksNothing(answersWhileInactive: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.unlockTapped)
    await phone.send(.scenePhaseChanged(.inactive))
    if answersWhileInactive { await phone.after { phone.biometrics.succeed() } }
    await phone.send(.scenePhaseChanged(.active))
    if !answersWhileInactive { await phone.after { phone.biometrics.succeed() } }
    await phone.openTyping()
    #expect(phone.content.isReady)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.state.root == .projects)
    #expect(phone.problems == [])
  }

  enum Loss: CaseIterable {
    case connectionGone
    case attachEnded
    case attachFailed
    case attachRefused
    case notReachable
    case attachNotOpened

    var reason: String {
      switch self {
      case .connectionGone, .attachFailed: "The Mac closed the typing connection."
      case .attachEnded: "The session on the Mac ended."
      case .attachRefused, .attachNotOpened: "Kage has no such session, tab or pull request."
      case .notReachable: "Kage couldn't reach the Mac."
      }
    }
  }

  @Test(arguments: Loss.allCases)
  func aLostTypingConnectionLocksTypingSaysWhyAndIsNotTriedAgainWithoutATap(loss: Loss) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.unlockTapped)
    await phone.after { phone.biometrics.succeed() }
    if loss == .notReachable {
      await phone.after { phone.typing.refuse(KageSSHError.unreachable) }
    } else {
      await phone.after { phone.typing.accept() }
      if loss != .attachNotOpened { await phone.after { phone.typing.openAttach() } }
      await phone.after {
        switch loss {
        case .connectionGone: phone.typing.end()
        case .attachEnded: phone.typing.endAttach(.ended)
        case .attachFailed: phone.typing.endAttach(.failed)
        case .attachRefused: phone.typing.endAttach(.refused(DeviceGateRefusal.unknownTarget.message))
        case .attachNotOpened:
          phone.typing.refuseAttach(
            SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownTarget.message))
        case .notReachable: break
        }
      }
    }
    #expect(phone.content == TypingContent(lock: .locked, isReady: false, reason: loss.reason))
    #expect(!phone.typing.isInUse)
    if phone.typing.connection != nil { await phone.after { phone.typing.end() } }
    await phone.wait(TypingPhone.fiveMinutes)
    await phone.waitForConnections(.seconds(5))
    #expect(phone.typing.endpoints.count == 1)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.state.projects.macs[id: phone.studio.id].map(SessionContent.init)?.isLive == true)

    await phone.unlock()
    #expect(phone.content == TypingContent(lock: .unlocked, isReady: true, reason: nil))
    #expect(phone.biometrics.asked == 3)
    #expect(phone.problems == [])
  }

  @Test(arguments: [true, false])
  func aDeviceThatMayOnlyViewIsToldThatTypingIsOffForItOnThatMac(isKeyKnown: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.mini)
    await phone.type(.unlockTapped)
    await phone.after { phone.biometrics.succeed() }
    if isKeyKnown {
      await phone.after { phone.typing.accept() }
      await phone.after {
        phone.typing.refuseAttach(
          SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.needsTypingKey.message))
      }
    } else {
      await phone.after { phone.typing.refuse(KageSSHError.notAccepted) }
    }
    let reason =
      "Typing is off for this device on mini. To allow it, open Kage on that Mac and choose Settings → iPhone & iPad."
    #expect(phone.content == TypingContent(lock: .locked, isReady: false, reason: reason))
    #expect(phone.typing.texts == [])
    #expect(phone.view(phone.mini).channels.count == 1)
    await phone.show(.first)
    #expect(phone.content.reason == nil, "one Mac's reason is shown for another")
  }

  @Test
  func onlyOneTypingConnectionExistsAndAnotherMacGetsItsOwnWithTheSameFaceID() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    await phone.show(.mini)
    #expect(phone.typing.connection?.isToldToClose == true)
    #expect(phone.typing.endpoints == [phone.studio.endpoint], "connects before the other connection is gone")
    await phone.press("early")
    await phone.after { phone.typing.end() }
    #expect(phone.typing.endpoints == [phone.studio.endpoint, phone.mini.endpoint])
    await phone.openTyping()
    await phone.press("2")
    #expect(phone.typing.written == [.init(session: phone.session(.mini), mac: phone.mini.endpoint, text: "2")])
    #expect(phone.biometrics.asked == 2)
    #expect(phone.passesUsed.suffix(2) == [phone.typingState.pass, phone.typingState.pass].compactMap(\.self)[...])
    #expect(phone.problems == [])
  }

  @Test
  func theListKeepsTypingUnlockedWithoutAnAttach() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    await phone.show(.list)
    #expect(phone.typing.attach == nil)
    #expect(phone.typing.isInUse)
    await phone.show(.second)
    #expect(phone.typing.attach?.session == phone.session(.second))
    await phone.after { phone.typing.openAttach() }
    #expect(phone.content.isReady)
    #expect(phone.typing.endpoints.count == 1)
    #expect(phone.problems == [])
  }

  @Test(arguments: [KageSSHError.notAccepted, .hostIdentityChanged])
  func aMacThatStopsTheViewConnectionForGoodLocksTyping(error: KageSSHError) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let view = phone.view(phone.studio)
    await phone.after { view.end() }
    #expect(phone.content.lock == .unlocked)
    #expect(!phone.content.isReady)
    await phone.waitForConnections(.seconds(1))
    await phone.after { view.refuse(error) }
    #expect(phone.content.lock == .locked)
    #expect(!phone.typing.isInUse)
    await phone.type(.unlockTapped)
    #expect(phone.biometrics.asked == 2, "asks for a Mac that refused this device")
  }

  @Test
  func forgettingTheMacClosesItsTypingConnection() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    try #require(phone.content.isReady)
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    #expect(phone.content.lock == .locked)
    #expect(!phone.typing.isInUse)
    #expect(phone.problems == [])
  }

  @Test
  func typingGoesOnWhenTheViewConnectionComesBack() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    await phone.after { phone.view(phone.studio).end() }
    await phone.press("unseen")
    await phone.waitForConnections(.seconds(1))
    await phone.connectViews()
    await phone.press("unseen")
    await phone.after { phone.view(phone.studio).send(.screen("new question")) }
    await phone.press("1")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.biometrics.asked == 2)
    #expect(phone.typing.endpoints.count == 1)
  }

  @Test
  func aTabThatGetsAnotherSessionTakesInputOnlyOnceTheNewOneIsShown() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    let replaced = "supa-3e9f6b3b-85e8-4e85-8b8a-3b909d5ecd44"
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].tabs[0].session = replaced
    let view = phone.view(phone.studio)
    await phone.waitForConnections(.seconds(10))
    await phone.after { view.answer(.success(snapshot.answer)) }
    await phone.press("for the old session")
    await phone.after { phone.typing.openAttach() }
    #expect(phone.typing.attach?.session == replaced)
    await phone.press("the old screen is still shown")
    #expect(phone.typing.texts == [])

    await phone.after { view.send(.ended) }
    await phone.waitForConnections(.seconds(10))
    await phone.after { view.answer(.success(snapshot.answer)) }
    await phone.after { view.send(.screen("new session")) }
    await phone.press("1")
    #expect(phone.typing.written == [.init(session: replaced, mac: phone.studio.endpoint, text: "1")])
  }

  @Test
  func theSessionGetsTheSizeTheScreenHasAlsoWhenItChangesWhileItOpens() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    let sizes = [40, 41, 42].map { TerminalSize(rows: $0, columns: 60) }
    await phone.type(.sizeChanged(sizes[0]))
    await phone.type(.unlockTapped)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.type(.sizeChanged(sizes[1]))
    await phone.after { phone.typing.openAttach() }
    #expect(phone.typing.attach?.sizes == Array(sizes[...1]))
    await phone.type(.sizeChanged(sizes[2]))
    await phone.type(.sizeChanged(sizes[2]))
    #expect(phone.typing.attach?.sizes == sizes)
  }

  @Test
  func theLockButtonLocksAtOnce() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.unlock()
    try #require(phone.content.isReady)
    await phone.type(.lockTapped)
    await phone.press("1")
    #expect(phone.content == TypingContent(lock: .locked, isReady: false, reason: nil))
    #expect(phone.typing.texts == [])
    #expect(!phone.typing.isInUse)
  }
}
