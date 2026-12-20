import Foundation

nonisolated struct PairedDevice: Codable, Equatable, Sendable {
  var id: UUID
  var name: String
  var viewKey: DeviceKey
  var typingKey: DeviceKey
  var addedAt: Date
  var push: DevicePushRegistration?
  var pushEnd: DevicePushEnd?
}

nonisolated enum DeviceAuthorizedKeys {
  static func adding(_ device: PairedDevice, cliPath: String, to contents: Data) -> Data {
    let lines = [
      line(device, key: device.viewKey, access: .view, options: "restrict", cliPath: cliPath),
      line(device, key: device.typingKey, access: .typing, options: "restrict,pty", cliPath: cliPath),
    ]
    return Data(lines.joined().utf8) + contents
  }

  static func removing(_ id: UUID, from contents: Data) -> Data {
    let endings = DeviceAccess.allCases.map { Data((" " + marker(id, $0)).utf8) }
    return keeping(in: contents) { text in !endings.contains(where: { text.suffix($0.count) == $0 }) }
  }

  static func keeping(in contents: Data, where keeps: (Data.SubSequence) -> Bool) -> Data {
    var kept = Data()
    var rest = contents[...]
    while !rest.isEmpty {
      let end = rest.firstIndex(of: UInt8(ascii: "\n"))
      let line = rest[rest.startIndex..<(end ?? rest.endIndex)]
      let text = line.last == UInt8(ascii: "\r") ? line.dropLast() : line
      let next = end.map { rest.index(after: $0) } ?? rest.endIndex
      if keeps(text) {
        kept.append(rest[rest.startIndex..<next])
      }
      rest = rest[next...]
    }
    return kept
  }

  static func mentions(_ key: DeviceKey, in contents: Data) -> Bool {
    contents.range(of: Data(key.blob.utf8)) != nil
  }

  static func isSafe(cliPath: String) -> Bool {
    cliPath.hasPrefix("/")
      && !cliPath.unicodeScalars.contains { "'\"\\".unicodeScalars.contains($0) || $0.value < 0x20 || $0.value == 0x7F }
  }

  private static func line(
    _ device: PairedDevice, key: DeviceKey, access: DeviceAccess, options: String, cliPath: String
  ) -> String {
    let command = "'\(cliPath)' host gate --device \(device.id.uuidString.lowercased()) --access \(access.rawValue)"
    return "\(options),command=\"\(command)\" \(key.text) \(marker(device.id, access))\n"
  }

  private static func marker(_ id: UUID, _ access: DeviceAccess) -> String {
    "kage-device:\(id.uuidString.lowercased()):\(access.rawValue)"
  }
}
