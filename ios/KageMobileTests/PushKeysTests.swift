import CryptoKit
import Foundation
import Security
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct PushKeysTests {
  private let studio = UUID()
  private let mini = UUID()

  @Test
  func eachMacGetsAKeyOfItsOwnMadeHereKeptOnlyOnThisDeviceAndReadableAfterTheFirstUnlock() throws {
    let keychain = MemoryPushKeychain()
    let keys = PushKeys(keychain: keychain.client, service: "test", group: "shared")
    let first = try keys.make(for: studio)
    let second = try keys.make(for: mini)

    #expect(first.publicKey.count == 32)
    #expect(first.publicKey != second.publicKey)
    let restored = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: first.privateKey)
    #expect(restored.publicKey.rawRepresentation == first.publicKey)
    #expect(Set(keychain.items.map(\.account)) == [studio.uuidString, mini.uuidString])
    for item in keychain.items {
      #expect(item.service == "test")
      #expect(item.group == "shared")
      #expect(item.accessibility == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }
    #expect(
      try keys.all().sorted { $0.mac.uuidString < $1.mac.uuidString }
        == [first, second].sorted { $0.mac.uuidString < $1.mac.uuidString })
  }

  @Test
  func aMacKeepsItsKeyUntilItIsRemovedAndRemovingOneLeavesTheOthers() throws {
    let keychain = MemoryPushKeychain()
    let keys = PushKeys(keychain: keychain.client, service: "test", group: "shared")
    let first = try keys.make(for: studio)
    _ = try keys.make(for: mini)

    #expect(try keys.make(for: studio) == first)
    #expect(try keys.key(for: studio) == first)
    try keys.remove(studio)
    #expect(try keys.key(for: studio) == nil)
    #expect(try keys.all().map(\.mac) == [mini])
    #expect(try keys.make(for: studio).publicKey != first.publicKey, "a Mac turned on again gets a new key")
  }

  @Test
  func whatTheAppToldAMacIsReadBackBesideItsKeyAndGoesWithIt() throws {
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let mac = try list.add(.studio())
    let records = PushRecords(
      keys: PushKeys(keychain: MemoryPushKeychain().client, service: "test", group: "shared"), macs: list)
    var record = try records.make(for: mac.id)
    record.told = PushTold(token: Data(repeating: 7, count: 32), environment: .development)
    record.isTurningOff = true
    try records.save(record)

    #expect(try records.record(for: mac.id) == record)
    #expect(try list.macs().first?.push == record.push)
    try records.remove(mac.id)
    #expect(try records.record(for: mac.id) == nil)
    #expect(try list.macs().first?.push == nil)
  }

  @Test
  func onlyThePublicKeyGoesToTheMac() throws {
    let key = try PushKeys(keychain: MemoryPushKeychain().client, service: "test", group: "shared").make(for: studio)
    let token = Data(repeating: 0xAB, count: 32)
    let address = try #require(key.address(token: token, environment: .production))
    let command = DeviceGateRequest.push(.register(address)).command

    #expect(address.publicKey == key.publicKey)
    #expect(command.contains(DevicePushAddress.hex(key.publicKey)))
    #expect(!command.contains(DevicePushAddress.hex(key.privateKey)))
    #expect(!command.contains(key.privateKey.base64EncodedString()))
  }

  @Test
  func aKeychainThatCantBeReadIsAProblemNotAnEmptyList() throws {
    let keychain = MemoryPushKeychain()
    let keys = PushKeys(keychain: keychain.client, service: "test", group: "shared")
    _ = try keys.make(for: studio)
    keychain.fail(with: .keychain(errSecInteractionNotAllowed))

    #expect(throws: DeviceKeyStoreError.keychain(errSecInteractionNotAllowed)) { try keys.all() }
  }

  @Test
  func theLiveKeychainKeepsThePushKeyInTheGroupTheNotificationPartReadsAfterTheFirstUnlock() throws {
    let group = try #require(PushKeys.liveGroup, "the app names no push group")
    #expect(group.hasSuffix("net.ninjaapps.kage.mobile.push"))
    let plugIns = try #require(Bundle.main.builtInPlugInsURL)
    let part = try #require(Bundle(url: plugIns.appending(path: "KageNotifications.appex")), "no notification part")
    #expect(part.object(forInfoDictionaryKey: PushKeys.groupKey) as? String == group)

    let service = PushKeys.liveService + ".test-" + UUID().uuidString
    let keys = PushKeys(keychain: .live, service: service, group: group)
    defer { try? keys.remove(studio) }
    let key = try keys.make(for: studio)
    #expect(try keys.all() == [key])

    let attributes = try #require(LiveKeychainAttributes.of(service: service, account: studio.uuidString))
    #expect(attributes[kSecAttrAccessGroup as String] as? String == group)
    #expect(
      attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    #expect(attributes[kSecAttrSynchronizable as String] as? Bool != true)
  }
}

extension PushKeysTests {
  /// Only the key may be in the item the notification part reads after the first unlock: what the app told a Mac is
  /// in that Mac's record in the paired-Mac list, readable only while this device is unlocked.
  @MainActor
  @Suite(.serialized, .onMainSerialExecutor)
  struct Stored {
    private struct OlderPairedMac: Decodable {
      var id: UUID
      var macName: String
      var endpoint: MacEndpoint
      var pairedAt: Date
    }

    private static func sharedFields(_ phone: TypingPhone) throws -> [Set<String>] {
      try phone.push.keychain.items.map { item in
        Set(try #require(JSONSerialization.jsonObject(with: item.data) as? [String: Any]).keys)
      }
    }

    private static func listed(_ phone: TypingPhone) throws -> Data {
      try #require(try phone.list.keychain.read(phone.list.service, PairedMacList.account))
    }

    private static func push(of mac: PairedMac, in phone: TypingPhone) throws -> [String: Any]? {
      let records = try #require(JSONSerialization.jsonObject(with: try listed(phone)) as? [[String: Any]])
      let record = try #require(records.first { $0["id"] as? String == mac.id.uuidString })
      return record["push"] as? [String: Any]
    }

    @Test(.timeLimit(.minutes(2)))
    func theSharedItemHoldsTheKeyAloneAndWhatTheMacWasToldIsInItsRecordInThePairedMacList() async throws {
      let phone = try await PushSettingsTests.arrived()
      await PushSettingsTests.turnedOn(phone, phone.studio)

      #expect(try Self.sharedFields(phone) == [["mac", "privateKey"]])
      let told = try #require(try Self.push(of: phone.studio, in: phone)?["told"] as? [String: Any])
      #expect(told["token"] as? String == Data.token(1).base64EncodedString())
      #expect(told["environment"] as? String == DevicePushEnvironment.development.rawValue)
      #expect(try Self.push(of: phone.mini, in: phone) == nil)

      await phone.push(.switchChanged(phone.studio.id, false))
      await phone.after { phone.typing.answerRun(.failure(KageSSHError.unreachable)) }
      #expect(try Self.sharedFields(phone) == [["mac", "privateKey"]])
      #expect(try Self.push(of: phone.studio, in: phone)?["isTurningOff"] as? Bool == true)
    }

    @Test(.timeLimit(.minutes(2)))
    func anOlderAppStillReadsTheListOfMacsWithWhatTheyWereToldInIt() async throws {
      let phone = try await PushSettingsTests.arrived()
      await PushSettingsTests.turnedOn(phone, phone.studio)

      let older = try JSONDecoder().decode([OlderPairedMac].self, from: try Self.listed(phone))
      #expect(older.map(\.id) == [phone.studio.id, phone.mini.id])
      #expect(older.map(\.macName) == [phone.studio.macName, phone.mini.macName])
    }
  }
}
