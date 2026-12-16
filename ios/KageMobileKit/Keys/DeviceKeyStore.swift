import Foundation
import LocalAuthentication
import Synchronization

public struct DeviceKeys: Sendable {
  public let view: EnclaveKey
  public let typing: EnclaveKey

  public init(view: EnclaveKey, typing: EnclaveKey) {
    self.view = view
    self.typing = typing
  }
}

public struct DeviceKeyStore: Sendable {
  public static let liveService = "net.ninjaapps.kage.mobile.device-keys"
  public static let protection = DeviceKeyProtection.biometryBound

  private static let turn = Mutex(())

  public var factory: EnclaveKeyFactory
  public var keychain: DeviceKeychain
  public var service: String

  public init(
    factory: EnclaveKeyFactory = .secureEnclave, keychain: DeviceKeychain = .live, service: String = liveService
  ) {
    self.factory = factory
    self.keychain = keychain
    self.service = service
  }

  /// Both keys, made when they don't exist yet. One Face ID in `context` serves every signature either key makes.
  public func keys(context: LAContext? = nil) throws -> DeviceKeys {
    try Self.turn.withLock { _ in try storedKeys(context) }
  }

  /// Two new keys in place of the ones kept so far. Whatever was paired with the old ones must pair again.
  public func freshKeys() throws -> DeviceKeys {
    try Self.turn.withLock { _ in
      try Task.checkCancellation()
      for role in DeviceKeyRole.allCases { try keychain.delete(service, role.rawValue) }
      return try storedKeys(nil)
    }
  }

  private func storedKeys(_ context: LAContext?) throws -> DeviceKeys {
    DeviceKeys(view: try key(.view, context), typing: try key(.typing, context))
  }

  private func key(_ role: DeviceKeyRole, _ context: LAContext?) throws -> EnclaveKey {
    if let blob = try keychain.read(service, role.rawValue) {
      return try factory.restore(blob, context)
    }
    let made = try makeKey()
    try keychain.add(
      DeviceKeychainItem(
        service: service, account: role.rawValue, data: made.wrappedBlob, accessibility: Self.protection.accessibility))
    return context == nil ? made : try factory.restore(made.wrappedBlob, context)
  }

  private func makeKey() throws -> EnclaveKey {
    do {
      return try factory.make(Self.protection)
    } catch {
      #if targetEnvironment(simulator)
        return try makeUnboundKey()
      #else
        throw error
      #endif
    }
  }

  #if targetEnvironment(simulator)
    private func makeUnboundKey() throws -> EnclaveKey {
      SupaLogger("DeviceKeys").warning(
        "KageSimulatorUnboundKey: the Simulator can't bind a Secure Enclave key to Face ID; this key isn't bound.")
      var unbound = Self.protection
      unbound.flags.remove(.biometryCurrentSet)
      return try factory.make(unbound)
    }
  #endif
}
