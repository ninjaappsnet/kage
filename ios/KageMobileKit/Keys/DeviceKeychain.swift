import Foundation
import Security

public struct DeviceKeychainItem: Equatable, Sendable {
  public var service: String
  public var account: String
  public var data: Data
  public var accessibility: String

  public init(service: String, account: String, data: Data, accessibility: String) {
    self.service = service
    self.account = account
    self.data = data
    self.accessibility = accessibility
  }
}

public struct DeviceKeychain: Sendable {
  public var read: @Sendable (_ service: String, _ account: String) throws -> Data?
  public var add: @Sendable (DeviceKeychainItem) throws -> Void
  public var delete: @Sendable (_ service: String, _ account: String) throws -> Void

  public init(
    read: @escaping @Sendable (_ service: String, _ account: String) throws -> Data?,
    add: @escaping @Sendable (DeviceKeychainItem) throws -> Void,
    delete: @escaping @Sendable (_ service: String, _ account: String) throws -> Void
  ) {
    self.read = read
    self.add = add
    self.delete = delete
  }

  public static let live = DeviceKeychain(
    read: { service, account in
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecUseDataProtectionKeychain as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
        kSecReturnData as String: true,
      ]
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess else { throw DeviceKeyStoreError.keychain(status) }
      return result as? Data
    },
    add: { item in
      let attributes: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: item.service,
        kSecAttrAccount as String: item.account,
        kSecAttrAccessible as String: item.accessibility,
        kSecAttrSynchronizable as String: false,
        kSecUseDataProtectionKeychain as String: true,
        kSecValueData as String: item.data,
      ]
      let status = SecItemAdd(attributes as CFDictionary, nil)
      guard status == errSecSuccess else { throw DeviceKeyStoreError.keychain(status) }
    },
    delete: { service, account in
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecUseDataProtectionKeychain as String: true,
      ]
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw DeviceKeyStoreError.keychain(status) }
    }
  )
}
