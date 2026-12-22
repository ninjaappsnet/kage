import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingLockFeatureTests {
  private static let instant = Duration.milliseconds(1)
  static let ready = TypingContent(lock: .unlocked, isReady: true)
  static let keyUnusable =
    "This device couldn't use its typing key. If Face ID or Touch ID was set up again since pairing, forget "
    + "every Mac on this device and pair again."

  @Test
  func theFaceIDThatOpensTheAppUnlocksTypingWhichConnectsToTheSessionOnScreen() async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.content.lock == .locked)
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.content.lock == .unlocked, "opening the app leaves typing locked")
    await phone.connectViews()
    #expect(phone.typing.endpoints.isEmpty, "connects though nothing needs it yet")

    await phone.show(.first)
    #expect(phone.typing.endpoints == [phone.studio.endpoint])
    #expect(phone.passesUsed.last == phone.biometrics.passes.first)
    #expect(phone.typing.attach == nil)
    await phone.after { phone.typing.accept() }
    #expect(phone.typing.attach?.session == phone.session(.first))
    #expect(!phone.content.isReady)
    #expect(phone.content.reason == "Opening the session for typing…")
    await phone.after { phone.typing.openAttach() }
    #expect(phone.content == Self.ready)

    await phone.type(phone.made(.paste("yes", pressesReturn: true)))
    #expect(phone.typing.written == [.init(session: phone.session(.first), mac: phone.studio.endpoint, text: "yes\r")])
    #expect(phone.biometrics.asked == 1, "Face ID is asked a second time")
    #expect(phone.problems == [])
  }

  @Test
  func inputIsDroppedAndNeverKeptUntilTheSessionIsOpenAndItsScreenIsLive() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first, live: false)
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
    #expect(phone.biometrics.asked == 1)
    #expect(phone.typing.endpoints.count == 1 && phone.typing.attaches == 1)
    #expect(phone.problems == [])
  }

  @Test
  func whoeverTypesLearnsWhetherTheInputWasHandedToTheSession() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    #expect(!phone.controls.input(.paste("draft", pressesReturn: true)))
    await phone.settle()
    await phone.openTyping()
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
  func withoutTheFaceIDItAsksForTypingStaysLockedAndNothingConnects(
    problem: BiometricsProblem, reason: String?
  ) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.type(.typeTapped)
    #expect(phone.biometrics.isAsking)
    #expect(phone.biometrics.reasons.last == "Type into sessions on Studio.")
    #expect(phone.content.lock == .asking)
    await phone.after { phone.biometrics.fail(problem) }
    #expect(phone.content == TypingContent(lock: .locked, reason: reason))
    #expect(phone.typing.endpoints.count == 1)
    await phone.wait(TypingPhone.fiveMinutes)
    #expect(phone.biometrics.asked == 2, "asks again by itself")
    await phone.type(.typeTapped)
    #expect(phone.biometrics.asked == 3)
  }

  @Test(arguments: [true, false])
  func typingLocks5MinutesAfterTheLastKeyOrTouchAndTheNextKeyAsksForFaceIDOfItsOwn(isKey: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.wait(TypingPhone.fiveMinutes - Self.instant)
    if isKey { await phone.press("1") } else { await phone.type(.used) }
    await phone.wait(TypingPhone.fiveMinutes - Self.instant)
    #expect(phone.content.isReady, "locked though the app was used")
    #expect(phone.typing.isInUse)

    await phone.wait(Self.instant)
    #expect(phone.content == TypingContent(lock: .locked, reason: "The app wasn't used for 5 minutes."))
    #expect(phone.typing.connection?.isToldToClose == true, "the typing connection stays open")
    #expect(phone.view(phone.studio).channels.count == 1, "the tab isn't watched any more")
    #expect(phone.biometrics.asked == 1, "asks by itself")
    await phone.type(.used)
    #expect(phone.content.lock == .locked && phone.biometrics.asked == 1, "a touch unlocks or asks")

    await phone.press("2")
    #expect(phone.biometrics.asked == 2, "the next key asks for no Face ID")
    await phone.after { phone.typing.end() }
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    await phone.openTyping()
    #expect(phone.content == Self.ready)
    #expect(phone.typing.texts == (isKey ? ["1"] : []), "the key that brought up Face ID is kept")
    await phone.press("3")
    #expect(phone.typing.texts.last == "3")
    #expect(phone.problems == [])
  }

  @Test
  func theFiveMinutesStartWhenTheAppOpensAlsoOnTheListOfProjects() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.wait(TypingPhone.fiveMinutes - Self.instant)
    #expect(phone.content.lock == .unlocked)
    await phone.wait(Self.instant)
    #expect(phone.content.lock == .locked)
    await phone.show(.first)
    #expect(phone.typing.endpoints.isEmpty, "opening a tab unlocks typing because the app is open")
    #expect(phone.biometrics.asked == 1)
  }

  enum TooLate: CaseIterable {
    case key
    case repeatedKey
    case unlockButton
    case touch
    case comingBack
    case anotherTab
    case snapshot
    case actionAnswer
  }

  @Test(arguments: TooLate.allCases)
  func whatComesAfterTheFiveMinutesDoesNotRenewThemThoughNoTimerRan(_ late: TooLate) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    if late == .actionAnswer { await phone.type(.run(Self.closing(on: phone.studio))) }
    phone.suspend(for: TypingPhone.fiveMinutes)
    switch late {
    case .key: await phone.press("1")
    case .repeatedKey: await phone.holdOn("1")
    case .unlockButton: await phone.type(.typeTapped)
    case .touch: await phone.type(.used)
    case .comingBack:
      await phone.send(.scenePhaseChanged(.inactive))
      await phone.send(.scenePhaseChanged(.active))
    case .anotherTab: await phone.show(.second)
    case .snapshot: await phone.replaceFirstSession()
    case .actionAnswer:
      await phone.after { phone.typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: Data()))) }
    }
    let asks = [.key, .repeatedKey, .unlockButton].contains(late)
    #expect(phone.content.lock == (asks ? .asking : .locked))
    #expect(phone.biometrics.asked == (asks ? 2 : 1))
    #expect(phone.typing.connection?.isToldToClose == true)
    #expect(phone.typing.texts == [])
    #expect(phone.problems == [])
  }

  @Test
  func leavingTheScreenLocksTypingAndTheNextOpeningUnlocksItAgain() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let pass = try #require(phone.biometrics.passes.last)
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.content.lock == .locked)
    #expect(phone.typing.connection?.isToldToClose == true)
    #expect(phone.typingState.pass == nil)
    #expect(pass.isDropped)
    await phone.after { phone.typing.end() }

    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.content.lock == .locked && phone.typing.endpoints.count == 1, "connects before Face ID")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.content.lock == .unlocked)
    #expect(phone.typing.endpoints.count == 2)
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.problems == [])
  }

  @Test(arguments: [true, false])
  func theFaceIDPromptItselfMakesTheAppInactiveAndThatLocksNothing(answersWhileInactive: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.type(.typeTapped)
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

  static func closing(on mac: PairedMac) -> TypingAction {
    TypingAction(id: UUID(), mac: mac.id, request: .closeTab(worktreeID: "/app", tabID: UUID()))
  }

  @Test(arguments: [TypingPhone.Shown.second, .mini])
  func onlyOneTypingConnectionExistsAndAnotherMacGetsItsOwnWithTheSameFaceID(next: TypingPhone.Shown) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.show(next)
    if next == .mini {
      #expect(phone.typing.connection?.isToldToClose == true)
      #expect(phone.typing.endpoints == [phone.studio.endpoint], "connects before the other connection is gone")
      await phone.press("early")
      await phone.after { phone.typing.end() }
      #expect(phone.typing.endpoints == [phone.studio.endpoint, phone.mini.endpoint])
    }
    await phone.openTyping()
    await phone.press("2")
    #expect(phone.typing.written == [.init(session: phone.session(next), mac: phone.mac(next).endpoint, text: "2")])
    #expect(phone.biometrics.asked == 1)
    #expect(Set(phone.passesUsed.map(ObjectIdentifier.init)).count == 1)
    #expect(phone.problems == [])
  }

  @Test
  func theListKeepsTypingUnlockedWithoutAnAttach() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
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
  func aMacThatStopsTheViewConnectionForGoodIsLeftAloneAndLocksNothing(error: KageSSHError) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let view = phone.view(phone.studio)
    await phone.after { view.end() }
    #expect(phone.content.lock == .unlocked)
    #expect(!phone.content.isReady)
    await phone.waitForConnections(.seconds(1))
    await phone.after { view.refuse(error) }
    #expect(phone.content.lock == .unlocked, "one Mac locks typing for the others")
    #expect(!phone.typing.isInUse)
    await phone.after { phone.typing.end() }
    await phone.type(.typeTapped)
    #expect(phone.biometrics.asked == 1 && phone.typing.endpoints.count == 1, "asks a Mac that refused this device")
    await phone.show(.mini)
    await phone.openTyping()
    #expect(phone.content.isReady && phone.biometrics.asked == 1)
  }

  @Test
  func forgettingTheMacClosesItsTypingConnectionAndLocksNothing() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.forget()
    #expect(phone.requests.last == .forgetThisDevice)
    #expect(try !phone.list.macs().map(\.id).contains(phone.studio.id))
    #expect(phone.content.lock == .unlocked)
    #expect(!phone.typing.isInUse)
    #expect(phone.problems == [])
  }

  @Test
  func typingGoesOnWhenTheViewConnectionComesBack() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.after { phone.view(phone.studio).end() }
    await phone.press("unseen")
    await phone.waitForConnections(.seconds(1))
    await phone.connectViews()
    await phone.press("unseen")
    await phone.after { phone.view(phone.studio).send(.screen("new question")) }
    await phone.press("1")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.biometrics.asked == 1)
    #expect(phone.typing.endpoints.count == 1)
  }

  @Test
  func aTabThatGetsAnotherSessionTakesInputOnlyOnceTheNewOneIsShown() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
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
  func theLockButtonLocksAtOnceAndTheNextUseAsksForFaceID() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    #expect(phone.content == TypingContent(lock: .locked))
    #expect(!phone.typing.isInUse)
    #expect(phone.biometrics.asked == 1)
    await phone.press("1")
    #expect(phone.content.lock == .asking)
    #expect(phone.biometrics.asked == 2)
    await phone.after { phone.typing.end() }
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    #expect(phone.content == Self.ready)
    #expect(phone.typing.texts == [])
    #expect(phone.problems == [])
  }
}
