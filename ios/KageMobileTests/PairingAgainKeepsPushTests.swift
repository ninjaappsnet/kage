import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

extension PairingFeatureTests {
  nonisolated static let pushesBeforePairingAgain: [PairedMacPush?] = [
    nil,
    PairedMacPush(told: PushTold(token: .token(1), environment: .development)),
    PairedMacPush(told: PushTold(token: .token(1), environment: .production), isTurningOff: true),
    PairedMacPush(told: nil, isTurningOff: true),
  ]

  @Test(arguments: pushesBeforePairingAgain)
  func pairingAgainWithAListedMacKeepsWhatThisDeviceToldItAboutNotifications(push: PairedMacPush?) async throws {
    let invite = DevicePairingInvite(
      id: UUID(), key: P256.Signing.PrivateKey().rawRepresentation, macName: "Studio", user: "someone", port: 22,
      addresses: ["127.0.0.1"], hostKeys: [String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)],
      expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let other = try list.add(.studio("mini"))
    let listed = try list.add(
      PairedMac(
        id: UUID(), macName: "Studio", endpoint: invite.endpoint, pairedAt: Date(timeIntervalSince1970: 1_700_000_000),
        push: push))
    var state = PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    state.invite = invite
    state.step = .showingCode("123456")
    let permit = SendPermit()
    state.attempt = permit
    let store = TestStore(initialState: state) {
      PairingAndStoring(list: list)
    } withDependencies: {
      $0.pairedMacList = list
      $0.date = DateGenerator { Date(timeIntervalSince1970: 1_799_999_900) }
    }
    store.exhaustivity = .off

    await store.send(.macConfirmed(permit, MacSnapshot(machineName: "Studio", repositories: [])))
    await store.receive(\.delegate)
    let stored = try list.macs()
    #expect(stored.map(\.id) == [other.id, listed.id])
    #expect(stored.last?.push?.told == push?.told)
    #expect(stored.last?.push?.isTurningOff == push?.isTurningOff)
  }
}

extension PushRegistrationTests {
  static func pairedAgain(_ phone: TypingPhone, _ mac: PairedMac) throws -> PairedMac {
    try phone.list.add(PairedMac(id: UUID(), macName: mac.macName, endpoint: mac.endpoint, pairedAt: .now))
  }

  @Test(.timeLimit(.minutes(2)))
  func aTurningOffThatCouldntReachTheMacIsStillToldOnTheNextUseAfterPairingAgain() async throws {
    let push = PushBench()
    let phone = try TypingPhone(push: push)
    var record = try push.stored(phone.studio, told: .token(1), .development, in: phone.list)
    record.isTurningOff = true
    try phone.pushRecords.save(record)
    _ = try Self.pairedAgain(phone, phone.studio)
    await phone.arrive()
    #expect(!phone.pushSettings(phone.studio).isOn)
    #expect(phone.pushSettings(phone.studio).note == PushSettingsContent.notReached("Studio"))

    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests == [.push(.turnOff)])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(try phone.push.keys.key(for: phone.studio.id) == nil)
    #expect(phone.pushSettings(phone.studio).note == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTurningOffOwedWhenTheMacIsPairedAgainWhileTheAppRunsIsToldOnceAndOnceMoreAfterARelaunch() async throws {
    let push = PushBench()
    let before = try TypingPhone(push: push)
    var record = try push.stored(before.studio, told: .token(1), .development, in: before.list)
    record.isTurningOff = true
    try before.pushRecords.save(record)
    await before.arrive()
    let again = try Self.pairedAgain(before, before.studio)
    await before.send(.projects(.macPaired(again, .studio())))
    #expect(before.requests == [])
    #expect(try before.pushRecords.record(for: before.studio.id)?.isTurningOff == true, "the owed turn-off went")

    let phone = try TypingPhone(relaunching: before)
    await phone.arrive()
    #expect(phone.pushSettings(phone.studio).note == PushSettingsContent.notReached("Studio"))
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests == [.push(.turnOff)])
  }
}

extension PushRegistrationTests {
  @Test(.timeLimit(.minutes(2)))
  func aMacPairedAgainWhoseNotificationsWereOnRegistersAgainOnTheNextUseWithTheSameToken() async throws {
    let push = PushBench()
    let before = try TypingPhone(push: push)
    let studio = try push.stored(before.studio, told: .token(1), .development, in: before.list)
    _ = try Self.pairedAgain(before, before.studio)
    let phone = try TypingPhone(relaunching: before)
    await phone.arrive()
    #expect(phone.pushSettings(phone.studio).isOn)
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests == [phone.register(.token(1), key: studio)].compactMap(\.self))
    #expect(phone.pushSettings(phone.studio).isOn)
    if phone.typing.runsInFlight > 0 { await phone.after { phone.typing.answerRun(.success(.carriedOut)) } }
    #expect(phone.pushSettings(phone.studio).isOn)

    let later = try TypingPhone(relaunching: phone)
    await later.arrive()
    await later.push(.tokenArrived(.token(1)))
    await later.type(.used)
    await later.waitForConnections(.seconds(30))
    #expect(later.requests == [], "registered again once the Mac had taken it")
    #expect(later.pushSettings(later.studio).isOn)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacPairedAgainWhileTheAppRunsRegistersAgainOnTheNextUseWithTheSameToken() async throws {
    let phone = try await PushSettingsTests.arrived()
    await PushSettingsTests.turnedOn(phone, phone.studio)
    let key = try phone.push.keys.key(for: phone.studio.id)
    let asked = phone.requests.count
    let again = try Self.pairedAgain(phone, phone.studio)
    await phone.send(.projects(.macPaired(again, .studio())))
    await phone.viewReturns(studio: .studio())
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(Array(phone.requests.dropFirst(asked)) == [phone.register(.token(1), key: key)].compactMap(\.self))
    #expect(phone.pushSettings(phone.studio).isOn)
  }
}

extension PushRegistrationTests {
  @Test
  func aStoredPushWithoutTheRegisterAgainMarkReadsAsItWasAndIsWrittenWithoutIt() throws {
    let push = PairedMacPush(told: PushTold(token: .token(1), environment: .development))
    let written = try #require(String(bytes: try JSONEncoder().encode(push), encoding: .utf8))
    #expect(!written.contains("registersAgain"))
    #expect(try JSONDecoder().decode(PairedMacPush.self, from: Data(written.utf8)) == push)
    #expect(push.pairedAgain.registersAgain == true)
    let owed = PairedMacPush(told: push.told, isTurningOff: true)
    #expect(owed.pairedAgain == owed)
  }
}

extension PushSettingsTests {
  @Test(.timeLimit(.minutes(2)))
  func theSwitchOfAMacPairedAgainShowsWhatItShowedBeforeAlsoAfterARelaunch() async throws {
    let before = try await Self.arrived()
    await Self.turnedOn(before, before.studio)
    #expect(before.pushSettings(before.studio).isOn)
    #expect(!before.pushSettings(before.mini).isOn)
    let again = try PushRegistrationTests.pairedAgain(before, before.studio)
    await before.send(.projects(.macPaired(again, .studio())))
    #expect(before.pushSettings(before.studio).isOn)

    let phone = try TypingPhone(relaunching: before)
    await phone.arrive()
    #expect(phone.pushSettings(phone.studio).isOn, "pairing again turned the switch off")
    #expect(!phone.pushSettings(phone.mini).isOn)
    #expect(phone.pushSettings(phone.studio).note == nil)
  }
}
