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
  func whatTheAppToldAMacIsKeptBesideItsKey() throws {
    let keys = PushKeys(keychain: MemoryPushKeychain().client, service: "test", group: "shared")
    var key = try keys.make(for: studio)
    key.told = PushKey.Told(token: Data(repeating: 7, count: 32), environment: .development)
    key.isTurningOff = true
    try keys.save(key)

    #expect(try keys.key(for: studio) == key)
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
