import CryptoKit
import Foundation
import LocalAuthentication
import NIOSSH

public struct EnclaveKey: Sendable {
  public let wrappedBlob: Data
  public let signingKey: NIOSSHPrivateKey
  public let publicKey: P256.Signing.PublicKey

  public init(wrappedBlob: Data, signingKey: NIOSSHPrivateKey, publicKey: P256.Signing.PublicKey) {
    self.wrappedBlob = wrappedBlob
    self.signingKey = signingKey
    self.publicKey = publicKey
  }

  init(_ key: SecureEnclave.P256.Signing.PrivateKey) {
    self.init(
      wrappedBlob: key.dataRepresentation, signingKey: NIOSSHPrivateKey(secureEnclaveP256Key: key),
      publicKey: key.publicKey)
  }

  var deviceKey: DeviceKey { DeviceKey(publicKey: publicKey) }
}

public struct EnclaveKeyFactory: Sendable {
  public var make: @Sendable (DeviceKeyProtection) throws -> EnclaveKey
  public var restore: @Sendable (_ blob: Data, _ context: LAContext?) throws -> EnclaveKey

  public init(
    make: @escaping @Sendable (DeviceKeyProtection) throws -> EnclaveKey,
    restore: @escaping @Sendable (_ blob: Data, _ context: LAContext?) throws -> EnclaveKey
  ) {
    self.make = make
    self.restore = restore
  }

  public static let secureEnclave = EnclaveKeyFactory(
    make: { protection in
      EnclaveKey(try SecureEnclave.P256.Signing.PrivateKey(accessControl: try protection.accessControl))
    },
    restore: { blob, context in
      EnclaveKey(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: context))
    }
  )
}
