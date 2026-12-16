import Foundation
import Security

public struct PairedMacsKeychain: Sendable {
  public var read: @Sendable (_ service: String, _ account: String) throws -> Data?
  public var add: @Sendable (DeviceKeychainItem) throws -> Void
  public var update: @Sendable (DeviceKeychainItem) throws -> Void
  public var delete: @Sendable (_ service: String, _ account: String) throws -> Void

  public init(
    read: @escaping @Sendable (_ service: String, _ account: String) throws -> Data?,
    add: @escaping @Sendable (DeviceKeychainItem) throws -> Void,
    update: @escaping @Sendable (DeviceKeychainItem) throws -> Void,
    delete: @escaping @Sendable (_ service: String, _ account: String) throws -> Void
  ) {
    self.read = read
    self.add = add
    self.update = update
    self.delete = delete
  }

  public static let live = PairedMacsKeychain(
    read: DeviceKeychain.live.read,
    add: DeviceKeychain.live.add,
    update: { item in
      let changes: [String: Any] = [
        kSecAttrAccessible as String: item.accessibility,
        kSecValueData as String: item.data,
      ]
      let status = SecItemUpdate(query(item.service, item.account), changes as CFDictionary)
      guard status == errSecSuccess else { throw DeviceKeyStoreError.keychain(status) }
    },
    delete: { service, account in
      let status = SecItemDelete(query(service, account))
      guard status == errSecSuccess || status == errSecItemNotFound else { throw DeviceKeyStoreError.keychain(status) }
    }
  )

  private static func query(_ service: String, _ account: String) -> CFDictionary {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecUseDataProtectionKeychain as String: true,
    ] as CFDictionary
  }
}
