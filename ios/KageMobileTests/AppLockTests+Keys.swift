import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension AppLockTests {
  enum CutOff: CaseIterable {
    case signatureFailsAfterLeaving
    case signatureFailsJustBeforeLeaving
    case leftWhileWaitingToTryAgain
    case retryFailsJustBeforeLeaving
  }

  enum FailedStep: CaseIterable {
    case request
    case confirmation
    case signature
  }

  @Test(arguments: CutOff.allCases)
  func aMacWhoseKeyLostItsFaceIDConnectsAgainByItselfOnceTheAppIsOpenAgain(cutOff: CutOff) async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    let mac = phone.view(phone.studio)
    #expect(mac.stage == .opening)
    if cutOff == .leftWhileWaitingToTryAgain || cutOff == .retryFailsJustBeforeLeaving {
      await phone.after { mac.refuse(KageSSHError.unreachable) }
    }
    if cutOff == .retryFailsJustBeforeLeaving { await phone.waitForConnections(.seconds(1)) }
    if cutOff == .signatureFailsJustBeforeLeaving || cutOff == .retryFailsJustBeforeLeaving {
      #expect(mac.stage == .opening)
      await phone.after { mac.refuse(KageSSHError.keyUnusable) }
    }
    await phone.send(.scenePhaseChanged(.inactive))
    await phone.send(.scenePhaseChanged(.background))
    if cutOff == .signatureFailsAfterLeaving { await phone.after { mac.refuse(KageSSHError.keyUnusable) } }
    await phone.after { phone.view(phone.mini).refuse(KageSSHError.keyUnusable) }
    let attempts = mac.attempts
    await phone.waitForConnections(.seconds(60))
    await phone.send(.scenePhaseChanged(.active))
    #expect(mac.attempts == attempts, "connects before Face ID")

    await phone.after { phone.biometrics.succeed() }
    #expect(mac.attempts == attempts + 1, "\(String(describing: phone.status(of: phone.studio)))")
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    await phone.connectViews()
    #expect(phone.status(of: phone.studio) == nil)
    #expect(phone.status(of: phone.mini) == nil)
    #expect(phone.problems == [])
  }

  @Test(arguments: FailedStep.allCases, [true, false])
  func pairingCutOffWhenItsFaceIDWasDroppedGoesOnOnceTheAppIsOpenAgain(
    at step: FailedStep, failsBeforeLeaving: Bool
  ) async throws {
    let phone = PairingPhone()
    await phone.opensWithFaceID()
    await phone.send(.pairAnotherMacTapped)
    if step != .request { await phone.send(.pairing(.inviteScanned(phone.invite))) }
    if !failsBeforeLeaving { await phone.leaves() }
    if step == .signature { phone.signatureFails(true) } else { phone.keysFail(true) }
    if step == .request { await phone.send(.pairing(.inviteScanned(phone.invite))) } else { phone.confirmAtTheMac() }
    await phone.pass(PairingFeature.confirmationPollInterval)
    if failsBeforeLeaving {
      #expect(phone.state.pairing?.step.hasFailed == true, "\(String(describing: phone.state.pairing?.step))")
      await phone.leaves()
    }
    phone.signatureFails(false)
    phone.keysFail(false)
    phone.confirmAtTheMac()
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.requests == (step == .request ? 0 : 1), "asks the Mac before Face ID")

    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == 1)
    await phone.pass(PairingFeature.confirmationPollInterval)
    #expect(phone.state.root == .projects, "\(String(describing: phone.state.pairing?.step))")
  }

  @Test
  func pairingTheMacTurnedDownStaysEndedWhenTheAppIsOpenedAgain() async throws {
    let phone = PairingPhone()
    await phone.opensWithFaceID()
    await phone.send(.pairAnotherMacTapped)
    await phone.send(.pairing(.inviteScanned("not an invite")))
    let ended = try #require(phone.state.pairing?.step)
    #expect(ended.hasFailed)
    await phone.leaves()
    await phone.opensWithFaceID()
    #expect(phone.state.pairing?.step == ended)
    #expect(phone.requests == 0)
  }
}

extension TypingPhone {
  fileprivate func status(of mac: PairedMac) -> ConnectionStatus? {
    state.projects.macs[id: mac.id].flatMap(ConnectionStatus.init)
  }
}

extension PairingFeature.State.Step {
  fileprivate var hasFailed: Bool {
    if case .failed = self { true } else { false }
  }
}
