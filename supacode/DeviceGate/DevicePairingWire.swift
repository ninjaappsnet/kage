import CryptoKit
import Foundation

nonisolated struct DevicePairingRequest: Equatable, Sendable {
  static let action = "pair"
  static let names = 1...64

  var name: String
  var view: DeviceKey
  var typing: DeviceKey

  var command: String {
    [DeviceGateRequest.protocolWord, Self.action, name, view.blob, typing.blob]
      .enumerated().map { $0.offset < 2 ? $0.element : DeviceGateWord.encode($0.element) }
      .joined(separator: " ")
  }

  static func parse(_ command: String?) -> Result<DevicePairingRequest, DeviceGateRefusal> {
    guard let command, !command.isEmpty else { return .failure(.noCommand) }
    let words = command.split(separator: " ", omittingEmptySubsequences: false)
    guard words.count >= 2, words[0] == DeviceGateRequest.protocolWord, words[1] == action else {
      return .failure(.unknownAction)
    }
    guard command.utf8.count <= DeviceGateRequest.longestCommand, words.count == 5,
      words.allSatisfy(DeviceGateWord.isPlain)
    else { return .failure(.malformed) }
    let arguments = words.dropFirst(2).map(DeviceGateWord.decode)
    guard let name = arguments[0], names.contains(name.count),
      let view = arguments[1].flatMap({ DeviceKey(DeviceKey.type + " " + $0) }),
      let typing = arguments[2].flatMap({ DeviceKey(DeviceKey.type + " " + $0) }), view != typing
    else { return .failure(.malformed) }
    return .success(DevicePairingRequest(name: name, view: view, typing: typing))
  }
}

nonisolated enum DevicePairingCode {
  static let length = 6
  private static let domain = "kage-pairing-v1"

  static func code(pairingID: UUID, view: DeviceKey, typing: DeviceKey) -> String {
    let input = [domain, pairingID.uuidString.lowercased(), view.text, typing.text].joined(separator: "\n")
    let value = SHA256.hash(data: Data(input.utf8)).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    let digits = String(value % 1_000_000)
    return String(repeating: "0", count: length - digits.count) + digits
  }
}

nonisolated struct DevicePairingInvite: Codable, Equatable, Sendable {
  static let prefix = "kage-pair:"
  static let currentVersion = 1
  static let hostKeyTypes: Set<String> = [
    "ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
  ]
  static let mostAddresses = 8
  static let mostHostKeys = 4
  static let longestText = 255

  var version: Int
  var id: UUID
  var key: Data
  var macName: String
  var user: String
  var port: Int
  var addresses: [String]
  var hostKeys: [String]
  var expiresAt: Date

  private enum CodingKeys: String, CodingKey {
    case version = "v"
    case id
    case key = "k"
    case macName = "m"
    case user = "u"
    case port = "p"
    case addresses = "a"
    case hostKeys = "h"
    case expiresAt = "e"
  }

  init(
    id: UUID, key: Data, macName: String, user: String, port: Int, addresses: [String], hostKeys: [String],
    expiresAt: Date
  ) {
    version = Self.currentVersion
    self.id = id
    self.key = key
    self.macName = macName
    self.user = user
    self.port = port
    self.addresses = addresses
    self.hostKeys = hostKeys
    self.expiresAt = expiresAt
  }

  var text: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    encoder.dateEncodingStrategy = .secondsSince1970
    let json = (try? encoder.encode(self)) ?? Data()
    return Self.prefix
      + json.base64EncodedString()
      .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }

  init?(text: String) {
    guard text.hasPrefix(Self.prefix) else { return nil }
    var body = String(text.dropFirst(Self.prefix.count)).replacing("-", with: "+").replacing("_", with: "/")
    body += String(repeating: "=", count: (4 - body.count % 4) % 4)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let data = Data(base64Encoded: body), let invite = try? decoder.decode(Self.self, from: data),
      invite.isWellFormed
    else { return nil }
    self = invite
  }

  private var isWellFormed: Bool {
    version == Self.currentVersion
      && key.count == 32 && (try? P256.Signing.PrivateKey(rawRepresentation: key)) != nil
      && (1...65_535).contains(port)
      && Self.isName(macName) && Self.isWord(user)
      && (1...Self.mostAddresses).contains(addresses.count) && addresses.allSatisfy(Self.isWord)
      && (1...Self.mostHostKeys).contains(hostKeys.count) && hostKeys.allSatisfy(Self.isHostKey)
  }

  private static func isName(_ value: String) -> Bool {
    (1...longestText).contains(value.count) && !value.unicodeScalars.contains(where: DeviceGateWord.isControl)
  }

  private static func isWord(_ value: String) -> Bool {
    isName(value) && !value.unicodeScalars.contains { $0.properties.isWhitespace }
  }

  private static func isHostKey(_ line: String) -> Bool {
    let parts = line.split(separator: " ")
    return parts.count == 2 && hostKeyTypes.contains(String(parts[0])) && Data(base64Encoded: String(parts[1])) != nil
  }
}
