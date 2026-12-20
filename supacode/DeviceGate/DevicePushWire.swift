import CryptoKit
import Foundation

/// Which of Apple's two push services a device's token belongs to.
nonisolated enum DevicePushEnvironment: String, Codable, Sendable, CaseIterable {
  case production
  case development
}

/// Where a device's notifications go, and the key they are encrypted for. The device keeps the private key.
nonisolated struct DevicePushAddress: Hashable, Sendable {
  static let tokenBytes = 16...128
  static let publicKeyBytes = 32

  let token: Data
  let environment: DevicePushEnvironment
  let publicKey: Data

  init?(token: Data, environment: DevicePushEnvironment, publicKey: Data) {
    guard Self.tokenBytes.contains(token.count), publicKey.count == Self.publicKeyBytes,
      (try? DevicePushSeal.seal(Data(), for: publicKey)) != nil
    else { return nil }
    self.token = token
    self.environment = environment
    self.publicKey = publicKey
  }
}

nonisolated enum DevicePushChange: Hashable, Sendable {
  case register(DevicePushAddress)
  case turnOff
}

nonisolated enum DevicePushKind: String, Codable, Sendable, CaseIterable {
  case question
  case permission
  case finished
  case failed

  /// What is said when the words of the event aren't known.
  var summary: String {
    switch self {
    case .question: "Has a question"
    case .permission: "Needs your permission"
    case .finished: "Finished"
    case .failed: "Stopped with an error"
    }
  }
}

/// What only the device can read. ``tab`` is the id the Mac's snapshot gives the tab.
nonisolated struct DevicePushMessage: Codable, Hashable, Sendable {
  static let longestTitle = 100
  static let longestText = 300

  var kind: DevicePushKind
  var tab: UUID
  var title: String
  var text: String
}

/// HPKE with X25519. The encapsulated key comes first, the sealed message after it.
nonisolated enum DevicePushSeal {
  nonisolated enum Problem: Error, Sendable { case malformed }

  private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
  private static let purpose = Data("kage-push-v1".utf8)
  private static let encapsulatedKeyBytes = 32
  /// The encapsulated key and the authentication tag.
  static let addedBytes = 48

  static func seal(_ message: Data, for publicKey: Data) throws -> Data {
    let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
    var sender = try HPKE.Sender(recipientKey: key, ciphersuite: suite, info: purpose)
    let sealed = try sender.seal(message)
    return sender.encapsulatedKey + sealed
  }

  static func open(_ sealed: Data, with privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
    guard sealed.count > encapsulatedKeyBytes else { throw Problem.malformed }
    var recipient = try HPKE.Recipient(
      privateKey: privateKey, ciphersuite: suite, info: purpose,
      encapsulatedKey: Data(sealed.prefix(encapsulatedKeyBytes)))
    return try recipient.open(Data(sealed.dropFirst(encapsulatedKeyBytes)))
  }
}

/// The body of a request to Apple: a fixed text for Apple and everybody else, and a sealed message.
nonisolated struct DevicePushBody: Codable, Equatable, Sendable {
  nonisolated struct Alert: Codable, Equatable, Sendable {
    var body: String
  }

  nonisolated struct Notification: Codable, Equatable, Sendable {
    var alert = Alert(body: DevicePushBody.fixedText)
    var sound = "default"
    var mutableContent = 1

    private enum CodingKeys: String, CodingKey {
      case alert
      case sound
      case mutableContent = "mutable-content"
    }
  }

  static let fixedText = "News from Claude"
  /// The bundle id of the app Apple brings the notification to.
  static let app = "net.ninjaapps.kage.mobile"
  static let largest = 4096

  var aps = Notification()
  var kage: Data

  static func sealed(_ message: DevicePushMessage, for publicKey: Data) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let plain = try fitting(message, encoder)
    return try encoder.encode(DevicePushBody(kage: DevicePushSeal.seal(plain, for: publicKey)))
  }

  /// Shortens the longer of title and text until the whole body keeps to ``largest``: an emoji is many bytes long.
  private static func fitting(_ message: DevicePushMessage, _ encoder: JSONEncoder) throws -> Data {
    let empty = try encoder.encode(DevicePushBody(kage: Data())).count
    let room = (largest - empty) / 4 * 3 - DevicePushSeal.addedBytes
    var message = message
    message.title = String(message.title.prefix(DevicePushMessage.longestTitle))
    message.text = String(message.text.prefix(DevicePushMessage.longestText))
    while true {
      if message.text.isEmpty { message.text = message.kind.summary }
      let plain = try encoder.encode(message)
      guard plain.count > room else { return plain }
      if message.text.utf8.count > message.title.utf8.count {
        message.text.removeLast()
      } else {
        message.title.removeLast()
      }
    }
  }

  static func message(
    in sealed: Data, with privateKey: Curve25519.KeyAgreement.PrivateKey
  ) throws -> DevicePushMessage {
    try JSONDecoder().decode(DevicePushMessage.self, from: DevicePushSeal.open(sealed, with: privateKey))
  }
}

nonisolated extension DevicePushAddress {
  var arguments: [String] { [environment.rawValue, Self.hex(token), Self.hex(publicKey)] }

  init?(_ arguments: [String]) {
    guard arguments.count == 3, let environment = DevicePushEnvironment(rawValue: arguments[0]),
      let token = Self.data(arguments[1]), let publicKey = Self.data(arguments[2])
    else { return nil }
    self.init(token: token, environment: environment, publicKey: publicKey)
  }

  static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

  private static func data(_ word: String) -> Data? {
    let digits = word.utf8.map(digit)
    guard digits.count.isMultiple(of: 2), !digits.contains(nil) else { return nil }
    let values = digits.compactMap { $0 }
    return Data(stride(from: 0, to: values.count, by: 2).map { values[$0] << 4 | values[$0 + 1] })
  }

  private static func digit(_ byte: UInt8) -> UInt8? {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
    default: nil
    }
  }
}
