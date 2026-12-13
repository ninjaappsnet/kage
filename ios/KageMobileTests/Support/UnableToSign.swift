import CryptoKit
import Foundation

@testable import KageMobileKit

extension EnclaveKey {
  private static let privatePart = 32

  static func unableToSign() throws -> EnclaveKey {
    let whole = try SecureEnclave.P256.Signing.PrivateKey().dataRepresentation
    let blanked = whole.dropLast(privatePart) + Data(count: privatePart)
    return EnclaveKey(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blanked))
  }
}
