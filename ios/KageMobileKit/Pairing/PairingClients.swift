import ComposableArchitecture
import Foundation
import NIOSSH

@DependencyClient
public struct DeviceKeysClient: Sendable {
  public var keys: @Sendable () async throws -> DeviceKeys
  public var freshKeys: @Sendable () async throws -> DeviceKeys
  /// The same keys, signing with the Face ID the user already gave.
  var unlocked: @Sendable (_ pass: BiometricPass) async throws -> DeviceKeys
}

extension DeviceKeysClient: DependencyKey {
  public static let liveValue = DeviceKeysClient(
    keys: { try liveStore.keys() }, freshKeys: { try liveStore.freshKeys() },
    unlocked: { try liveStore.keys(context: $0.context) })

  private static var liveStore: DeviceKeyStore {
    @Dependency(\.enclaveKeyFactory) var factory
    @Dependency(\.deviceKeychain) var keychain
    return DeviceKeyStore(factory: factory, keychain: keychain)
  }
}

extension EnclaveKeyFactory: DependencyKey {
  public static let liveValue = secureEnclave
  public static let testValue = EnclaveKeyFactory(
    make: unimplemented("EnclaveKeyFactory.make"), restore: unimplemented("EnclaveKeyFactory.restore"))
}

extension DeviceKeychain: DependencyKey {
  public static let liveValue = live
  public static let testValue = DeviceKeychain(
    read: unimplemented("DeviceKeychain.read"), add: unimplemented("DeviceKeychain.add"),
    delete: unimplemented("DeviceKeychain.delete"))
}

@DependencyClient
public struct MacConnectionClient: Sendable {
  public var run:
    @Sendable (_ command: String, _ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey, _ permit: SendPermit)
      async throws -> KageSSHOutput
  public var authenticate:
    @Sendable (_ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey, _ permit: SendPermit) async throws -> Void
}

extension MacConnectionClient: DependencyKey {
  public static let liveValue = MacConnectionClient(
    run: { command, endpoint, key, permit in
      try await KageSSH.run(command, on: endpoint, key: key, permit: permit)
    },
    authenticate: { endpoint, key, permit in
      try await KageSSH.authenticate(on: endpoint, key: key, permit: permit)
    }
  )
}

extension DependencyValues {
  public var enclaveKeyFactory: EnclaveKeyFactory {
    get { self[EnclaveKeyFactory.self] }
    set { self[EnclaveKeyFactory.self] = newValue }
  }

  public var deviceKeychain: DeviceKeychain {
    get { self[DeviceKeychain.self] }
    set { self[DeviceKeychain.self] = newValue }
  }

  public var deviceKeys: DeviceKeysClient {
    get { self[DeviceKeysClient.self] }
    set { self[DeviceKeysClient.self] = newValue }
  }

  public var macConnection: MacConnectionClient {
    get { self[MacConnectionClient.self] }
    set { self[MacConnectionClient.self] = newValue }
  }
}
