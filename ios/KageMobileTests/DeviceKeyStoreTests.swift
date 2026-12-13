import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import Security
import Synchronization
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct DeviceKeyStoreTests {
  @Test
  func bothKeysAreMadeInTheEnclaveBoundToTheEnrolledBiometryAndReadableOnlyHereWhileUnlocked() throws {
    let enclave = RecordingEnclave()
    let keychain = MemoryKeychain()
    let keys = try DeviceKeyStore(factory: enclave.factory, keychain: keychain.client, service: "test").keys()

    let asked = enclave.madeWith
    #expect(asked.count == 2)
    for protection in asked {
      #expect(protection.flags == [.privateKeyUsage, .biometryCurrentSet])
      #expect(protection.accessibility == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }
    #expect(keys.view.publicKey.rawRepresentation != keys.typing.publicKey.rawRepresentation)
    #expect(
      keychain.items.sorted { $0.account < $1.account }
        == [
          DeviceKeychainItem(
            service: "test", account: "typing", data: keys.typing.wrappedBlob,
            accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String),
          DeviceKeychainItem(
            service: "test", account: "view", data: keys.view.wrappedBlob,
            accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String),
        ]
    )
  }

  @Test
  func theKeysTheAppUsesAreAskedForBoundToTheEnrolledBiometry() async throws {
    let enclave = RecordingEnclave()
    let keychain = MemoryKeychain()
    let keys = try await withDependencies {
      $0.enclaveKeyFactory = enclave.factory
      $0.deviceKeychain = keychain.client
    } operation: {
      try await DeviceKeysClient.liveValue.keys()
    }

    #expect(enclave.madeWith == [.biometryBound, .biometryBound])
    #expect(DeviceKeyProtection.biometryBound.flags == [.privateKeyUsage, .biometryCurrentSet])
    #expect(
      Set(keychain.items.map(\.accessibility)) == [kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String])
    #expect(keychain.items.map(\.service) == Array(repeating: DeviceKeyStore.liveService, count: 2))
    #expect(keychain.items.map(\.data) == [keys.view.wrappedBlob, keys.typing.wrappedBlob])
  }

  #if targetEnvironment(simulator)
    @Test
    func onlyARefusalOfTheBoundKeyMakesTheSimulatorAskForAnUnboundOne() throws {
      let enclave = RecordingEnclave(refusesBiometry: true)
      let keychain = MemoryKeychain()
      _ = try DeviceKeyStore(factory: enclave.factory, keychain: keychain.client, service: "test").keys()

      var unbound = DeviceKeyProtection.biometryBound
      unbound.flags = .privateKeyUsage
      #expect(enclave.madeWith == [.biometryBound, unbound, .biometryBound, unbound])
      #expect(keychain.items.count == 2)
    }
  #endif

  @Test
  func keysAreReadBackFromTheirWrappedBlobsAndNeverMadeAgain() throws {
    let enclave = RecordingEnclave()
    let keychain = MemoryKeychain()
    let store = DeviceKeyStore(factory: enclave.factory, keychain: keychain.client, service: "test")
    let first = try store.keys()
    let second = try store.keys()

    #expect(enclave.madeWith.count == 2)
    #expect(enclave.restored.sorted { $0.count < $1.count } == [first.view.wrappedBlob, first.typing.wrappedBlob])
    #expect(second.view.publicKey.rawRepresentation == first.view.publicKey.rawRepresentation)
    #expect(second.typing.publicKey.rawRepresentation == first.typing.publicKey.rawRepresentation)
    #expect(keychain.items.count == 2)
  }

  @Test
  func theAccessControlHandedToTheEnclaveHasTheDeclaredFlagsAndAccessibility() throws {
    let made = try DeviceKeyStore.protection.accessControl
    let wanted = try Self.accessControl(
      kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet])
    #expect(CFEqual(made, wanted), "\(made) is not \(wanted)")

    let weaker: [(CFString, SecAccessControlCreateFlags)] = [
      (kSecAttrAccessibleWhenUnlocked, [.privateKeyUsage, .biometryCurrentSet]),
      (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet]),
      (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryAny]),
      (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence]),
      (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage]),
      (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.biometryCurrentSet]),
    ]
    for (accessibility, flags) in weaker {
      let other = try Self.accessControl(accessibility, flags)
      #expect(!CFEqual(made, other), "\(made) can't be told from \(other)")
    }
  }

  @Test
  func theKeysTheAppUsesAreTheEnclaveKeysInItsKeychainItems() async throws {
    let service = DeviceKeyStore.liveService
    let hadKeys = try !LiveKeychainItems.all(service: service).isEmpty
    defer { if !hadKeys { LiveKeychainItems.delete(service: service) } }

    let keys = try await withDependencies {
      $0.enclaveKeyFactory = .liveValue
      $0.deviceKeychain = .liveValue
    } operation: {
      try await DeviceKeysClient.liveValue.keys()
    }
    let items = try LiveKeychainItems.all(service: service)
    #expect(items.map(\.account).sorted() == ["typing", "view"])
    for (account, key) in [("view", keys.view), ("typing", keys.typing)] {
      let item = try #require(items.first { $0.account == account })
      let stored = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: item.data)
      #expect(key.wrappedBlob == item.data)
      #expect(key.publicKey.rawRepresentation == stored.publicKey.rawRepresentation)
      #expect(key.signingKey.publicKey == NIOSSHPrivateKey(secureEnclaveP256Key: stored).publicKey)
    }
  }

  private static func accessControl(
    _ accessibility: CFString, _ flags: SecAccessControlCreateFlags
  ) throws -> SecAccessControl {
    try #require(SecAccessControlCreateWithFlags(nil, accessibility, flags, nil))
  }

  #if targetEnvironment(simulator)
    @Test
    func theSimulatorsEnclaveRefusesAKeyBoundToBiometry() {
      #expect(throws: (any Error).self) { try EnclaveKeyFactory.liveValue.make(.biometryBound) }
    }
  #endif

  @Test
  func theLiveStoreKeepsOnlyTheEnclavesWrappedBlobInThisDeviceOnlyItems() throws {
    let service = "net.ninjaapps.kage.mobile.tests.\(UUID().uuidString)"
    defer { LiveKeychainItems.delete(service: service) }
    let keys = try DeviceKeyStore(factory: .liveValue, keychain: .liveValue, service: service).keys()

    let items = try LiveKeychainItems.all(service: service)
    #expect(items.count == 2)
    let blobs = Dictionary(uniqueKeysWithValues: items.map { ($0.account, $0.data) })
    #expect(blobs["view"] == keys.view.wrappedBlob)
    #expect(blobs["typing"] == keys.typing.wrappedBlob)
    for item in items {
      #expect(item.accessibility == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
      #expect(!item.synchronizable)
      #expect((try? P256.Signing.PrivateKey(rawRepresentation: item.data)) == nil)
      #expect((try? P256.Signing.PrivateKey(x963Representation: item.data)) == nil)
      #expect(
        try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: item.data).publicKey.rawRepresentation
          == (item.account == "view" ? keys.view : keys.typing).publicKey.rawRepresentation)
    }
  }
}

final class RecordingEnclave: Sendable {
  private struct Log {
    var madeWith: [DeviceKeyProtection] = []
    var restored: [Data] = []
    var keys: [Data: P256.Signing.PrivateKey] = [:]
  }

  private let log = Mutex(Log())
  private let refusesBiometry: Bool

  init(refusesBiometry: Bool = false) { self.refusesBiometry = refusesBiometry }

  var madeWith: [DeviceKeyProtection] { log.withLock { $0.madeWith } }
  var restored: [Data] { log.withLock { $0.restored } }

  var factory: EnclaveKeyFactory {
    EnclaveKeyFactory(
      make: { protection in
        try self.log.withLock { log in
          log.madeWith.append(protection)
          if self.refusesBiometry, protection.flags.contains(.biometryCurrentSet) {
            throw CocoaError(.featureUnsupported)
          }
          let key = P256.Signing.PrivateKey()
          let blob = Data("wrapped by the enclave #\(log.madeWith.count)".utf8)
          log.keys[blob] = key
          return Self.enclaveKey(key, blob)
        }
      },
      restore: { blob in
        try self.log.withLock { log in
          log.restored.append(blob)
          guard let key = log.keys[blob] else { throw CocoaError(.coderInvalidValue) }
          return Self.enclaveKey(key, blob)
        }
      }
    )
  }

  private static func enclaveKey(_ key: P256.Signing.PrivateKey, _ blob: Data) -> EnclaveKey {
    EnclaveKey(wrappedBlob: blob, signingKey: NIOSSHPrivateKey(p256Key: key), publicKey: key.publicKey)
  }
}

final class MemoryKeychain: Sendable {
  private let stored = Mutex<[DeviceKeychainItem]>([])

  var items: [DeviceKeychainItem] { stored.withLock { $0 } }

  var client: DeviceKeychain {
    DeviceKeychain(
      read: { service, account in
        self.stored.withLock { $0.first { $0.service == service && $0.account == account }?.data }
      },
      add: { item in self.stored.withLock { $0.append(item) } }
    )
  }
}

enum LiveKeychainItems {
  struct Item {
    var account: String
    var data: Data
    var accessibility: String?
    var synchronizable: Bool
  }

  static func all(service: String) throws -> [Item] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecMatchLimit as String: kSecMatchLimitAll,
      kSecReturnAttributes as String: true,
      kSecReturnData as String: true,
      kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return rows.map { row in
      Item(
        account: row[kSecAttrAccount as String] as? String ?? "",
        data: row[kSecValueData as String] as? Data ?? Data(),
        accessibility: row[kSecAttrAccessible as String] as? String,
        synchronizable: (row[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue ?? false
      )
    }
  }

  static func delete(service: String) {
    SecItemDelete(
      [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
        kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
      ] as CFDictionary)
  }
}
