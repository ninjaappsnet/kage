import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct PushSettingsTests {
  static func arrived(_ push: PushBench = PushBench()) async throws -> TypingPhone {
    let phone = try TypingPhone(push: push)
    await phone.arrive()
    return phone
  }

  /// Turns the switch on and lets iOS give the token and the Mac take it.
  static func turnedOn(_ phone: TypingPhone, _ mac: PairedMac, token: Data = .token(1)) async {
    await phone.push(.switchChanged(mac.id, true))
    await phone.push(.tokenArrived(token))
    if phone.typing.connection?.stage != .open { await phone.after { phone.typing.accept() } }
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
  }

  @Test(.timeLimit(.minutes(2)))
  func iOSIsAskedForPermissionOnlyWhenTheSwitchOfAMacIsTurnedOn() async throws {
    let phone = try await Self.arrived()
    await phone.push(.settingsShown(phone.studio.id))
    #expect(phone.push.asked == 0, "asked before the switch")
    #expect(phone.push.tokensAsked == 0)
    #expect(phone.requests == [])
    #expect(!phone.pushSettings(phone.studio).isOn)

    await phone.push(.switchChanged(phone.studio.id, true))
    #expect(phone.push.asked == 1)
    #expect(phone.push.tokensAsked == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func turningOnRegistersWithThatMacAloneWithAppleTokenItsEnvironmentAndANewPublicKey() async throws {
    let phone = try await Self.arrived()
    await phone.push(.switchChanged(phone.studio.id, true))
    #expect(phone.pushSettings(phone.studio).isChanging)
    #expect(phone.pushSettings(phone.studio).progress == "Waiting for Apple…")
    #expect(phone.requests == [], "registered before Apple gave a token")
    await phone.push(.tokenArrived(.token(1)))
    #expect(phone.pushSettings(phone.studio).progress == "Waiting for Studio…")
    await phone.after { phone.typing.accept() }
    let key = try phone.push.keys.key(for: phone.studio.id)
    #expect(key != nil, "no key before registering")
    #expect(phone.requests == [phone.register(.token(1), key: key)].compactMap(\.self))
    #expect(!phone.pushSettings(phone.studio).isOn, "on before the Mac took it")

    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.pushSettings(phone.studio).isOn)
    #expect(!phone.pushSettings(phone.studio).isChanging)
    #expect(!phone.pushSettings(phone.mini).isOn)
    #expect(
      try phone.pushRecords.record(for: phone.studio.id)?.told == PushTold(token: .token(1), environment: .development))
    #expect(try phone.push.keys.key(for: phone.mini.id) == nil)
    #expect(phone.requests.count == 1)
    #expect(phone.biometrics.asked == 1, "typing was unlocked by the app's Face ID")
  }

  @Test(.timeLimit(.minutes(2)))
  func aRefusedPermissionLeavesTheSwitchOffSaysWhereToAllowItAndTellsNoMac() async throws {
    let push = PushBench()
    push.answers(false)
    let phone = try await Self.arrived(push)
    await phone.push(.switchChanged(phone.studio.id, true))

    let settings = phone.pushSettings(phone.studio)
    #expect(!settings.isOn)
    #expect(!settings.isChanging)
    #expect(
      settings.note
        == "Notifications are off for Kage in iOS. Allow them in the Settings app under Notifications → Kage, "
        + "then turn this on again."
    )
    #expect(push.tokensAsked == 0)
    #expect(phone.requests == [])
    #expect(try push.keys.all() == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func aRegistrationTheMacRefusesLeavesTheSwitchOffWithTheReasonAndNoKey() async throws {
    let phone = try await Self.arrived()
    await phone.push(.switchChanged(phone.studio.id, true))
    await phone.push(.tokenArrived(.token(1)))
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(.failed("This Mac couldn't carry out the request."))) }

    let settings = phone.pushSettings(phone.studio)
    #expect(!settings.isOn)
    #expect(!settings.isChanging)
    #expect(settings.note == "Studio didn't turn on notifications: This Mac couldn't carry out the request.")
    #expect(try phone.push.keys.all() == [])
    #expect(try phone.list.macs().first { $0.id == phone.studio.id }?.push == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacTooOldForNotificationsSaysToUpdateKageThere() async throws {
    let phone = try await Self.arrived()
    await phone.push(.switchChanged(phone.studio.id, true))
    await phone.push(.tokenArrived(.token(1)))
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(.failed("This key can only be used by Kage.", status: 77))) }

    #expect(phone.pushSettings(phone.studio).note == "Update Kage on Studio to get its notifications here.")
    #expect(try phone.push.keys.all() == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func turningOffTellsTheMacFirstAndDropsTheKeyOnlyOnceTheMacTookIt() async throws {
    let phone = try await Self.arrived()
    await Self.turnedOn(phone, phone.studio)
    await phone.push(.switchChanged(phone.studio.id, false))
    #expect(phone.requests.last == .push(.turnOff))
    #expect(try phone.push.keys.key(for: phone.studio.id) != nil, "dropped before the Mac took it")
    #expect(phone.pushSettings(phone.studio).isChanging)

    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try phone.push.keys.key(for: phone.studio.id) == nil)
    #expect(!phone.pushSettings(phone.studio).isOn)
    #expect(phone.pushSettings(phone.studio).note == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func whenTheMacCantBeReachedTurningOffSaysItsNotificationsGoOnAndTellsItOnceItIsConnectedAgain() async throws {
    let phone = try await Self.arrived()
    await Self.turnedOn(phone, phone.studio)
    await phone.push(.switchChanged(phone.studio.id, false))
    await phone.after { phone.typing.answerRun(.failure(KageSSHError.unreachable)) }

    let settings = phone.pushSettings(phone.studio)
    #expect(!settings.isOn)
    #expect(!settings.isChanging)
    #expect(
      settings.note
        == "Kage couldn't reach Studio, so its notifications go on until Kage can tell it, or until you remove "
        + "this device on Studio, in Kage's Settings → iPhone & iPad."
    )
    #expect(
      try phone.pushRecords.record(for: phone.studio.id)?.isTurningOff == true, "the key went before the Mac knew")
    let asked = phone.requests.count

    await phone.after { phone.view(phone.studio).end() }
    await phone.viewReturns(studio: .studio())
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests.count == asked + 1)
    #expect(phone.requests.last == .push(.turnOff))
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try phone.push.keys.key(for: phone.studio.id) == nil)
    #expect(phone.pushSettings(phone.studio).note == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func turningOnAgainBeforeTheMacWasToldOfTheOffRegistersAgain() async throws {
    let phone = try await Self.arrived()
    await Self.turnedOn(phone, phone.studio)
    await phone.push(.switchChanged(phone.studio.id, false))
    await phone.after { phone.typing.answerRun(.failure(KageSSHError.unreachable)) }
    await phone.push(.switchChanged(phone.studio.id, true))
    await phone.push(.tokenArrived(.token(1)))
    if phone.typing.connection?.stage != .open { await phone.after { phone.typing.accept() } }
    #expect(phone.requests.last.map { if case .push(.register) = $0 { true } else { false } } == true)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.pushSettings(phone.studio).isOn)
    #expect(try phone.pushRecords.record(for: phone.studio.id)?.isTurningOff == false)
  }

  @Test(.timeLimit(.minutes(2)))
  func forgettingAMacWithNotificationsOnRemovesThisDeviceThereFirstThenForgetsItAndItsKey() async throws {
    let phone = try await Self.arrived()
    await Self.turnedOn(phone, phone.studio)
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    #expect(phone.requests.last == .forgetThisDevice)
    #expect(!phone.requests.contains(.push(.turnOff)))
    #expect(try phone.list.macs().map(\.id).contains(phone.studio.id), "forgotten before the Mac was told")

    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try !phone.list.macs().map(\.id).contains(phone.studio.id))
    #expect(try phone.push.keys.all() == [])
    await phone.waitForAlerts()
    #expect(phone.alert == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func forgettingAMacThatCantBeToldStillForgetsItAndSaysTheDeviceMayStillHaveAccessThere() async throws {
    let phone = try await Self.arrived()
    await Self.turnedOn(phone, phone.studio)
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    await phone.after { phone.typing.answerRun(.failure(KageSSHError.unreachable)) }

    #expect(try !phone.list.macs().map(\.id).contains(phone.studio.id))
    #expect(try phone.push.keys.all() == [])
    await phone.waitForAlerts()
    #expect(phone.alertTitle == ForgetMacTests.mayStillHaveAccess)
    #expect(phone.alertMessage == ForgetMacTests.removeItThere)
  }

  @Test(.timeLimit(.minutes(2)))
  func forgettingAMacWithoutNotificationsStillRemovesThisDeviceThere() async throws {
    let phone = try await Self.arrived()
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [.forgetThisDevice])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try !phone.list.macs().map(\.id).contains(phone.studio.id))
  }

  @Test(.timeLimit(.minutes(2)))
  func theExplanationSaysWhatShowsWhereAndThatItsEncrypted() async throws {
    let phone = try await Self.arrived()
    let explanation = phone.pushSettings(phone.studio).explanation
    #expect(explanation.contains("Studio"))
    #expect(explanation.contains("Show Previews"))
    #expect(explanation.contains("Face ID"))
    #expect(explanation.contains("encrypted"))
  }
}
