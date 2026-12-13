import ComposableArchitecture
import Foundation
import NIOSSH

@DependencyClient
public struct DeviceKeysClient: Sendable {
  public var keys: @Sendable () async throws -> DeviceKeys
}

extension DeviceKeysClient: DependencyKey {
  public static let liveValue = DeviceKeysClient(keys: {
    @Dependency(\.enclaveKeyFactory) var factory
    @Dependency(\.deviceKeychain) var keychain
    return try DeviceKeyStore(factory: factory, keychain: keychain).keys()
  })
}

extension EnclaveKeyFactory: DependencyKey {
  public static let liveValue = secureEnclave
  public static let testValue = EnclaveKeyFactory(
    make: unimplemented("EnclaveKeyFactory.make"), restore: unimplemented("EnclaveKeyFactory.restore"))
}

extension DeviceKeychain: DependencyKey {
  public static let liveValue = live
  public static let testValue = DeviceKeychain(
    read: unimplemented("DeviceKeychain.read"), add: unimplemented("DeviceKeychain.add"))
}

@DependencyClient
public struct MacConnectionClient: Sendable {
  public var run:
    @Sendable (_ command: String, _ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey) async throws -> KageSSHOutput
  public var authenticate: @Sendable (_ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey) async throws -> Void
}

extension MacConnectionClient: DependencyKey {
  public static let liveValue = MacConnectionClient(
    run: { command, endpoint, key in try await KageSSH.run(command, on: endpoint, key: key) },
    authenticate: { endpoint, key in try await KageSSH.authenticate(on: endpoint, key: key) }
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
