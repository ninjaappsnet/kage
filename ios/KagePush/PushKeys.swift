import CryptoKit
import Foundation
import Security

struct PushKeychainItem: Equatable, Sendable {
  var service: String
  var account: String
  var group: String
  var data: Data
  var accessibility: String
}

enum PushKeychainError: Error, Equatable {
  case keychain(OSStatus)
}

/// The Keychain as the push keys use it: one shared group, items found by service and account.
struct PushKeychain: Sendable {
  var readAll: @Sendable (_ service: String, _ group: String) throws -> [String: Data]
  var write: @Sendable (PushKeychainItem) throws -> Void
  var delete: @Sendable (_ service: String, _ account: String, _ group: String) throws -> Void

  static let live = PushKeychain(
    readAll: { service, group in
      var query = query(service, group)
      query[kSecMatchLimit as String] = kSecMatchLimitAll
      query[kSecReturnAttributes as String] = true
      query[kSecReturnData as String] = true
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      if status == errSecItemNotFound { return [:] }
      guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
        throw PushKeychainError.keychain(status)
      }
      return rows.reduce(into: [:]) { items, row in
        guard let account = row[kSecAttrAccount as String] as? String, let data = row[kSecValueData as String] as? Data
        else { return }
        items[account] = data
      }
    },
    write: { item in
      var match = query(item.service, item.group)
      match[kSecAttrAccount as String] = item.account
      let changes: [String: Any] = [
        kSecValueData as String: item.data, kSecAttrAccessible as String: item.accessibility,
      ]
      let updated = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
      if updated == errSecSuccess { return }
      guard updated == errSecItemNotFound else { throw PushKeychainError.keychain(updated) }
      var attributes = match.merging(changes) { $1 }
      attributes[kSecAttrSynchronizable as String] = false
      let added = SecItemAdd(attributes as CFDictionary, nil)
      guard added == errSecSuccess else { throw PushKeychainError.keychain(added) }
    },
    delete: { service, account, group in
      var match = query(service, group)
      match[kSecAttrAccount as String] = account
      let status = SecItemDelete(match as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw PushKeychainError.keychain(status) }
    })

  private static func query(_ service: String, _ group: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccessGroup as String: group,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }
}

/// What the app keeps for one Mac whose notifications are on, or whose turning off hasn't reached it yet.
public struct PushKey: Codable, Equatable, Sendable {
  struct Told: Codable, Equatable, Sendable {
    var token: Data
    var environment: DevicePushEnvironment
  }

  var mac: UUID
  var privateKey: Data
  /// The token and environment that Mac was last told and took.
  var told: Told?
  /// Turning off couldn't be told to that Mac yet.
  var isTurningOff = false

  var publicKey: Data {
    (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey))?.publicKey.rawRepresentation ?? Data()
  }

  func address(token: Data, environment: DevicePushEnvironment) -> DevicePushAddress? {
    DevicePushAddress(token: token, environment: environment, publicKey: publicKey)
  }

  func opens(_ sealed: Data) -> DevicePushMessage? {
    guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey) else { return nil }
    return try? DevicePushBody.message(in: sealed, with: key)
  }
}

/// The keys that decrypt notifications, one per Mac, readable by the app and its notification part after the
/// device's first unlock.
struct PushKeys: Sendable {
  static let liveService = "net.ninjaapps.kage.mobile.push-keys"
  static let groupKey = "KagePushKeychainGroup"
  static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

  static var liveGroup: String? { Bundle.main.object(forInfoDictionaryKey: groupKey) as? String }

  static var live: PushKeys? { liveGroup.map { PushKeys(keychain: .live, service: liveService, group: $0) } }

  var keychain: PushKeychain
  var service: String
  var group: String

  func all() throws -> [PushKey] {
    try keychain.readAll(service, group).compactMap { account, data in
      guard let key = try? JSONDecoder().decode(PushKey.self, from: data), key.mac.uuidString == account else {
        return nil
      }
      return key
    }
  }

  func key(for mac: UUID) throws -> PushKey? { try all().first { $0.mac == mac } }

  /// The Mac's key, made when it has none.
  func make(for mac: UUID) throws -> PushKey {
    if let key = try key(for: mac) { return key }
    let key = PushKey(mac: mac, privateKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation)
    try save(key)
    return key
  }

  func save(_ key: PushKey) throws {
    try keychain.write(
      PushKeychainItem(
        service: service, account: key.mac.uuidString, group: group, data: try JSONEncoder().encode(key),
        accessibility: Self.accessibility))
  }

  func remove(_ mac: UUID) throws { try keychain.delete(service, mac.uuidString, group) }
}
