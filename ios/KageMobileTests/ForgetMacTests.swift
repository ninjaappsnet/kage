import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// Forget This Mac removes this device from that Mac too, and always finishes on this device.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ForgetMacTests {
  static let mayStillHaveAccess = "This Device May Still Have Access to Studio"
  static let removeItThere =
    "Kage couldn't confirm that Studio removed this device. On Studio, open Kage's Settings → iPhone & iPad and "
    + "choose Remove… for this device."

  private func forget(_ phone: TypingPhone) async {
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
  }

  private func isForgotten(_ phone: TypingPhone) throws -> Bool {
    try !phone.list.macs().map(\.id).contains(phone.studio.id)
  }

  private func expectQuiet(_ phone: TypingPhone) async throws {
    #expect(try isForgotten(phone))
    await phone.waitForAlerts()
    #expect(phone.alert == nil, "\(String(describing: phone.alertTitle))")
  }

  private func expectAlert(_ phone: TypingPhone) async throws {
    #expect(try isForgotten(phone))
    await phone.waitForAlerts()
    #expect(phone.alertTitle == Self.mayStillHaveAccess)
    #expect(phone.alertMessage == Self.removeItThere)
  }

  @Test(.timeLimit(.minutes(2)))
  func theQuestionSaysThatTheMacRemovesThisDeviceToo() async throws {
    let phone = try await PushSettingsTests.arrived()
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alertTitle == "Forget Studio?")
    #expect(
      phone.alertMessage
        == "Its projects disappear from this device, and Studio removes this device: it can't connect to Studio or "
        + "get its notifications until you pair again.")
  }

  @Test(.timeLimit(.minutes(2)))
  func oneRemovalIsSentAndAConfirmedOneFinishesWithoutAnAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [.forgetThisDevice])
    #expect(try !isForgotten(phone), "forgotten before the Mac answered")

    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    try await expectQuiet(phone)
    await phone.wait(.seconds(60))
    #expect(phone.requests == [.forgetThisDevice], "sent after Forget finished")
  }

  @Test(.timeLimit(.minutes(2)))
  func withNotificationsOnTheRemovalTakesThePlaceOfTurningThemOff() async throws {
    let phone = try await PushSettingsTests.arrived()
    await PushSettingsTests.turnedOn(phone, phone.studio)
    let before = phone.requests.count
    await forget(phone)
    #expect(Array(phone.requests.dropFirst(before)) == [.forgetThisDevice])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try phone.push.keys.all() == [])
    try await expectQuiet(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacThatNoLongerTakesTheKeyIsForgottenWithoutAnAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.refuse(KageSSHError.notAccepted) }
    #expect(phone.requests == [])
    try await expectQuiet(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacOutOfReachIsForgottenWithTheAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.refuse(KageSSHError.unreachable) }
    #expect(phone.requests == [])
    try await expectAlert(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func anAnswerLostWithTheConnectionIsForgottenWithTheAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [.forgetThisDevice])
    await phone.after { phone.typing.end() }
    try await expectAlert(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTypingKeyThatCantSignIsForgottenWithTheAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(try !isForgotten(phone), "gave up before asking for a Face ID of its own")
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(phone.requests == [])
    try await expectAlert(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func anotherAnswerOfTheMacIsForgottenWithTheAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    let refusal = KageSSHOutput.failed(DeviceGateRefusal.unknownAction.message, status: 77)
    await phone.after { phone.typing.answerRun(.success(refusal)) }
    try await expectAlert(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func aViewConnectionRefusedWhileTheRemovalRunsFinishesWithoutAnAlert() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [.forgetThisDevice])
    let view = phone.view(phone.studio)
    await phone.after { view.end() }
    await phone.waitForConnections(.seconds(1))
    await phone.after { view.refuse(KageSSHError.notAccepted) }
    try await expectQuiet(phone)
    #expect(phone.requests == [.forgetThisDevice])
  }

  @Test(.timeLimit(.minutes(2)))
  func aSecondForgetWhileTheFirstIsOnItsWayAsksNothingAndSendsNothingMore() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.waitForAlerts()
    #expect(phone.alert == nil, "asks again: \(String(describing: phone.alertTitle))")
    await phone.push(.forgetConfirmed(phone.studio.id))
    #expect(phone.requests == [.forgetThisDevice])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    try await expectQuiet(phone)
    #expect(phone.requests == [.forgetThisDevice])
  }

  @Test(.timeLimit(.minutes(2)))
  func aKeyForNotificationsThatFailsLateLeavesTheRemovalOnItsWay() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.push(.keyMade(phone.studio.id, .failure(DeviceKeyStoreError.accessControl)))
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    try await expectQuiet(phone)
  }

  @Test(.timeLimit(.minutes(2)))
  func theOtherMacIsLeftAlone() async throws {
    let phone = try await PushSettingsTests.arrived()
    await forget(phone)
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try phone.list.macs().map(\.id) == [phone.mini.id])
    #expect(phone.typing.endpoints == [phone.studio.endpoint])
  }
}
