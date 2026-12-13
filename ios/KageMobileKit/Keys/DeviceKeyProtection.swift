import Foundation
import Security

public enum DeviceKeyRole: String, CaseIterable, Sendable {
  case view
  case typing
}

public struct DeviceKeyProtection: Equatable, Sendable {
  public var flags: SecAccessControlCreateFlags
  public var accessibility: String

  public static let biometryBound = DeviceKeyProtection(
    flags: [.privateKeyUsage, .biometryCurrentSet],
    accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)

  var accessControl: SecAccessControl {
    get throws {
      var error: Unmanaged<CFError>?
      guard let control = SecAccessControlCreateWithFlags(nil, accessibility as CFString, flags, &error) else {
        throw error.map { $0.takeRetainedValue() as any Error } ?? DeviceKeyStoreError.accessControl
      }
      return control
    }
  }
}

public enum DeviceKeyStoreError: Error, Equatable, Sendable {
  case accessControl
  case keychain(OSStatus)
}
