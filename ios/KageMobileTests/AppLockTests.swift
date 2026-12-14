import ComposableArchitecture
import CryptoKit
import Foundation
import LocalAuthentication
import Synchronization
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct AppLockTests {
  @Test
  func beforeFaceIDTheAppConnectsToNoMacAndAfterItTheViewKeysSignWithThatFaceID() async throws {
    let phone = try TypingPhone()
    #expect(phone.state.root == .locked)
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.state.root == .locked)
    #expect(phone.biometrics.asked == 1)
    #expect(phone.biometrics.reasons == ["Open Kage."])
    await phone.waitForConnections(.seconds(60))
    #expect(phone.views.values.map(\.attempts) == [0, 0])
    #expect(phone.biometrics.asked == 1)

    await phone.after { phone.biometrics.succeed() }
    #expect(phone.state.root == .projects)
    #expect(phone.views.values.map(\.attempts) == [1, 1])
    let pass = try #require(phone.biometrics.passes.first)
    #expect(phone.passesUsed == [pass, pass])
    #expect(phone.problems == [])
  }

  @Test(arguments: [true, false])
  func theFaceIDPromptMakesTheAppInactiveAndAsksOnlyOnce(answersWhileInactive: Bool) async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    await phone.send(.scenePhaseChanged(.inactive))
    if answersWhileInactive { await phone.after { phone.biometrics.fail() } }
    await phone.send(.scenePhaseChanged(.active))
    if !answersWhileInactive { await phone.after { phone.biometrics.fail() } }
    #expect(phone.biometrics.asked == 1, "a second prompt without a tap")
    #expect(phone.state.root == .locked)
    #expect(phone.state.lock.problem == "Kage couldn't confirm it's you. Try again.")

    await phone.send(.lock(.unlockTapped))
    await phone.send(.lock(.unlockTapped))
    #expect(phone.biometrics.asked == 2)
    await phone.send(.scenePhaseChanged(.inactive))
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.state.root == .projects)
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.state.root == .projects)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.problems == [])
  }

  @Test
  func leavingTheScreenLocksTheAppDropsItsFaceIDAndAsksAgainOnTheWayBack() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let pass = try #require(phone.state.lock.pass)
    await phone.send(.scenePhaseChanged(.inactive))
    #expect(phone.state.root == .projects)
    #expect(phone.views.values.allSatisfy { !$0.isToldToClose })

    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.state.root == .locked)
    #expect(phone.state.lock.pass == nil)
    #expect(pass.isDropped)
    #expect(phone.views.values.allSatisfy { $0.isToldToClose })
    await phone.after { for view in phone.views.values { view.end() } }
    await phone.send(.scenePhaseChanged(.inactive))
    #expect(phone.biometrics.asked == 1, "asks before the app is on screen")
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.views.values.map(\.attempts) == [1, 1])
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.views.values.map(\.attempts) == [2, 2])
    #expect(phone.passesUsed.suffix(2).allSatisfy { $0 == phone.biometrics.passes.last })
    #expect(phone.problems == [])
  }

  @Test
  func leavingWhileFaceIDIsAskedTakesThePromptAwayAndALateAnswerOpensNothing() async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    let late = AppLockFeature.Answer(attempt: phone.state.lock.attempt, result: .success(ScriptedBiometrics.pass()))
    await phone.send(.scenePhaseChanged(.background))
    #expect(!phone.biometrics.isAsking)
    await phone.send(.lock(.answered(late)))
    #expect(phone.state.root == .locked)
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.biometrics.asked == 2)
    await phone.send(.lock(.answered(late)))
    #expect(phone.state.root == .locked)
    #expect(phone.views.values.map(\.attempts) == [0, 0])
    #expect(phone.biometrics.isAsking)
  }

  @Test(arguments: [
    (BiometricsProblem.cancelled, nil),
    (
      .notSetUp,
      "Kage opens only with Face ID or Touch ID, and neither is set up here. Set one up in the Settings app, then try "
        + "again."
    ),
    (
      .unavailable,
      "Kage can't use Face ID or Touch ID here. If you turned it off for Kage, allow it in the Settings app, then try "
        + "again."
    ),
  ])
  func aLockedAppSaysWhatToDo(problem: BiometricsProblem, text: String?) async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.fail(problem) }
    #expect(phone.state.lock.problem == text)
    #expect(phone.state.root == .locked)
    await phone.send(.lock(.unlockTapped))
    #expect(phone.state.lock.problem == nil)
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.state.root == .projects)
  }

  @Test(.timeLimit(.minutes(1)))
  func faceIDIsAskedForWithoutAPasscodeAndCancellingTakesThePromptAway() async throws {
    let context = RecordingContext()
    let pass = try await BiometricsClient.live { context }.unlock("Open Kage.")
    #expect(pass.context === context)
    #expect(context.asked.map(\.policy) == [.deviceOwnerAuthenticationWithBiometrics])
    #expect(context.asked.map(\.reason) == ["Open Kage."])
    #expect(context.localizedFallbackTitle == "", "the prompt offers the passcode")
    #expect(!context.isInvalid)
    pass.drop()
    #expect(context.isInvalid)
    #expect(pass.isDropped)

    let held = RecordingContext(holds: true)
    let asking = Task { try await BiometricsClient.live { held }.unlock("Open Kage.") }
    for await _ in held.begun { break }
    asking.cancel()
    await #expect(throws: BiometricsProblem.cancelled) { try await asking.value }
    #expect(held.isInvalid)
  }

  @Test(arguments: [
    (LAError.Code.biometryNotEnrolled, BiometricsProblem.notSetUp), (.passcodeNotSet, .notSetUp),
    (.biometryNotAvailable, .unavailable), (.biometryLockout, .lockedOut), (.authenticationFailed, .notRecognized),
    (.userCancel, .cancelled), (.systemCancel, .cancelled), (.appCancel, .cancelled), (.userFallback, .cancelled),
  ])
  func everyWayFaceIDFailsHasItsReason(code: LAError.Code, problem: BiometricsProblem) async {
    await #expect(throws: problem) {
      try await BiometricsClient.live { RecordingContext(fails: code) }.unlock("Open Kage.")
    }
  }

  @Test
  func bothKeysComeBackWithTheFaceIDTheyWereAskedForWith() async throws {
    let contexts = Mutex<[ObjectIdentifier?]>([])
    let enclave = RecordingEnclave()
    let keychain = MemoryKeychain()
    let pass = BiometricPass()
    try await withDependencies {
      $0.enclaveKeyFactory = EnclaveKeyFactory(
        make: enclave.factory.make,
        restore: { blob, context in
          contexts.withLock { $0.append(context.map(ObjectIdentifier.init)) }
          return try enclave.factory.restore(blob, context)
        })
      $0.deviceKeychain = keychain.client
    } operation: {
      let client = DeviceKeysClient.liveValue
      _ = try await client.keys()
      _ = try await client.unlocked(pass)
    }
    #expect(contexts.withLock { $0 } == [ObjectIdentifier(pass.context), ObjectIdentifier(pass.context)])
  }

  @Test
  func pairingWaitsForFaceIDAndStopsAskingTheMacWhileTheAppIsLocked() async throws {
    let phone = PairingPhone()
    await phone.send(.scenePhaseChanged(.active))
    await phone.send(.pairAnotherMacTapped)
    await phone.send(.pairing(.inviteScanned(phone.invite)))
    #expect(phone.requests == 0, "asks a Mac before Face ID")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == 1)
    #expect(phone.state.pairing?.step.isShowingCode == true)
    await phone.pass(PairingFeature.confirmationPollInterval)
    #expect(phone.checks == 1)

    await phone.send(.scenePhaseChanged(.background))
    await phone.pass(.seconds(30))
    await phone.send(.scenePhaseChanged(.active))
    await phone.pass(.seconds(30))
    #expect(phone.checks == 1, "asks a Mac while the app is locked")
    #expect(phone.state.pairing?.step.isShowingCode == true)
    await phone.after { phone.biometrics.succeed() }
    await phone.pass(PairingFeature.confirmationPollInterval)
    #expect(phone.checks == 2)
    #expect(phone.requests == 1, "asks the Mac for another pairing")
  }
}

private final class RecordingContext: LAContext, @unchecked Sendable {
  struct Asked {
    var policy: LAPolicy
    var reason: String
  }

  private struct Record {
    var asked: [Asked] = []
    var isInvalid = false
    var held: ((Bool, (any Error)?) -> Void)?
  }

  let begun: AsyncStream<Void>
  private let begins: AsyncStream<Void>.Continuation
  private let record = Mutex(Record())
  private let holds: Bool
  private let failure: LAError.Code?

  init(holds: Bool = false, fails failure: LAError.Code? = nil) {
    (begun, begins) = AsyncStream.makeStream()
    (self.holds, self.failure) = (holds, failure)
    super.init()
  }

  var asked: [Asked] { record.withLock { $0.asked } }
  var isInvalid: Bool { record.withLock { $0.isInvalid } }

  override func evaluatePolicy(
    _ policy: LAPolicy, localizedReason: String, reply: @escaping @Sendable (Bool, (any Error)?) -> Void
  ) {
    record.withLock { record in
      record.asked.append(Asked(policy: policy, reason: localizedReason))
      if holds { record.held = reply }
    }
    begins.yield()
    if !holds { reply(failure == nil, failure.map { LAError($0) }) }
  }

  override func invalidate() {
    let held = record.withLock { record in
      record.isInvalid = true
      defer { record.held = nil }
      return record.held
    }
    held?(false, LAError(.appCancel))
  }
}
