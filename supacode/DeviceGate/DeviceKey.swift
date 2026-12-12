import Foundation

nonisolated struct DeviceKey: Equatable, Sendable {
  static let type = "ecdsa-sha2-nistp256"

  let text: String

  init?(_ raw: String) {
    let parts = raw.split(separator: " ")
    guard !raw.contains(where: \.isNewline), parts.count >= 2, parts[0] == Self.type,
      let data = Data(base64Encoded: String(parts[1])), Self.isP256(data)
    else { return nil }
    text = Self.type + " " + data.base64EncodedString()
  }

  var blob: String { String(text.dropFirst(Self.type.count + 1)) }

  private static func isP256(_ data: Data) -> Bool {
    var rest = data[...]
    guard nextField(&rest) == Data(type.utf8), nextField(&rest) == Data("nistp256".utf8),
      let point = nextField(&rest), point.count == 65, point.first == 0x04
    else { return false }
    return rest.isEmpty
  }

  private static func nextField(_ rest: inout Data.SubSequence) -> Data? {
    guard rest.count >= 4 else { return nil }
    let length = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    rest = rest.dropFirst(4)
    guard rest.count >= length else { return nil }
    defer { rest = rest.dropFirst(length) }
    return Data(rest.prefix(length))
  }
}

nonisolated extension DeviceKey: Codable {
  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    guard let key = DeviceKey(raw) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ECDSA P-256 public key.")
    }
    self = key
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(text)
  }
}
