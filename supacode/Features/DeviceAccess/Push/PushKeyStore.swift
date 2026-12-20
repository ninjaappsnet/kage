import Dependencies
import Foundation
import Security

nonisolated struct PushKeyClient: Sendable {
  var load: @Sendable () async throws -> ApplePushKey?
  var save: @Sendable (ApplePushKey) async throws -> Void
  var remove: @Sendable () async throws -> Void
}

nonisolated extension PushKeyClient: TestDependencyKey {
  static let testValue = PushKeyClient(
    load: unimplemented("PushKeyClient.load", placeholder: nil),
    save: unimplemented("PushKeyClient.save"),
    remove: unimplemented("PushKeyClient.remove"))
}

nonisolated extension DependencyValues {
  var pushKeyClient: PushKeyClient {
    get { self[PushKeyClient.self] }
    set { self[PushKeyClient.self] = newValue }
  }
}

/// Where Apple's key may be kept. Tests and the dev sandbox never get near the login Keychain.
nonisolated enum PushKeyPlace: Equatable, Sendable {
  case keychain(service: String)
  case memory

  static let testHostVariable = "XCTestConfigurationFilePath"

  static func choose(environment: [String: String], bundleIdentifier: String?) -> PushKeyPlace {
    guard let bundleIdentifier, bundleIdentifier != DevSandboxHome.bundleIdentifier,
      environment[DevSandboxHome.homeEnvironmentKey] == nil,
      environment[testHostVariable] == nil
    else { return .memory }
    return .keychain(service: bundleIdentifier + ".apple-push-key")
  }

  func client(_ items: KeychainItems = .system) -> PushKeyClient {
    switch self {
    case .keychain(let service): PushKeychain(service: service, items: items).client
    case .memory: PushKeyMemory().client
    }
  }
}

/// The calls of the Security framework the key needs.
nonisolated struct KeychainItems: Sendable {
  var add: @Sendable ([CFString: Any]) -> OSStatus
  var copy: @Sendable ([CFString: Any]) -> (OSStatus, Data?)
  var update: @Sendable ([CFString: Any], [CFString: Any]) -> OSStatus
  var delete: @Sendable ([CFString: Any]) -> OSStatus

  static let system = KeychainItems(
    add: { SecItemAdd($0 as CFDictionary, nil) },
    copy: { query in
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      return (status, result as? Data)
    },
    update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
    delete: { SecItemDelete($0 as CFDictionary) }
  )
}

/// One item of the login Keychain that stays on this Mac.
nonisolated struct PushKeychain: Sendable {
  nonisolated struct Problem: LocalizedError, Equatable, Sendable {
    var status: OSStatus

    var errorDescription: String? { "This Mac's Keychain refused (\(status))." }
  }

  var service: String
  var items: KeychainItems

  var client: PushKeyClient {
    PushKeyClient(load: { try load() }, save: { try save($0) }, remove: { try remove() })
  }

  func load() throws -> ApplePushKey? {
    let (status, data) = items.copy(
      identity.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 })
    guard status != errSecItemNotFound else { return nil }
    guard status == errSecSuccess, let data else { throw Problem(status: status) }
    return try JSONDecoder().decode(ApplePushKey.self, from: data)
  }

  func save(_ key: ApplePushKey) throws {
    let data = try JSONEncoder().encode(key)
    var status = items.update(identity, [kSecValueData: data])
    if status == errSecItemNotFound {
      let kept: [CFString: Any] = [
        kSecValueData: data, kSecAttrLabel: "Kage: Apple push key",
        kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      status = items.add(identity.merging(kept) { $1 })
    }
    guard status == errSecSuccess else { throw Problem(status: status) }
  }

  func remove() throws {
    let status = items.delete(identity)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem(status: status) }
  }

  private var identity: [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "apple-push-key",
      kSecAttrSynchronizable: false,
    ]
  }
}

private actor PushKeyMemory {
  private var key: ApplePushKey?

  nonisolated var client: PushKeyClient {
    PushKeyClient(load: { await self.key }, save: { await self.keep($0) }, remove: { await self.keep(nil) })
  }

  private func keep(_ key: ApplePushKey?) { self.key = key }
}
