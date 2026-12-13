import Foundation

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

  public func keys() throws -> DeviceKeys {
    DeviceKeys(view: try key(.view), typing: try key(.typing))
  }

  private func key(_ role: DeviceKeyRole) throws -> EnclaveKey {
    if let blob = try keychain.read(service, role.rawValue) {
      return try factory.restore(blob)
    }
    let made = try makeKey()
    try keychain.add(
      DeviceKeychainItem(
        service: service, account: role.rawValue, data: made.wrappedBlob, accessibility: Self.protection.accessibility))
    return made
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
