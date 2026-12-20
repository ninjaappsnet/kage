import Foundation

nonisolated enum DeviceWatchFrame: UInt8, Sendable {
  case screen = 1
  case output = 2
  case ended = 3

  func encoded(_ payload: Data) -> Data {
    let length = UInt32(payload.count)
    return Data([rawValue]) + withUnsafeBytes(of: length.bigEndian) { Data($0) } + payload
  }
}

nonisolated struct DeviceWatchScreen: Equatable, Sendable {
  static let sizeLength = 4

  var rows: Int
  var columns: Int
  var content: Data

  init(rows: Int, columns: Int, content: Data) {
    self.rows = rows
    self.columns = columns
    self.content = content
  }

  init?(payload: Data) {
    guard payload.count >= Self.sizeLength else { return nil }
    let size = [UInt8](payload.prefix(Self.sizeLength)).map(Int.init)
    self.init(
      rows: size[0] << 8 | size[1], columns: size[2] << 8 | size[3], content: Data(payload.dropFirst(Self.sizeLength)))
  }

  var payload: Data { Data([rows >> 8, rows, columns >> 8, columns].map { UInt8(truncatingIfNeeded: $0) }) + content }
}

nonisolated struct ZmxMessage: Equatable, Sendable {
  nonisolated enum Tag {
    static let input: UInt8 = 0
    static let output: UInt8 = 1
    static let resize: UInt8 = 2
    static let info: UInt8 = 6
    static let history: UInt8 = 8
    static let send: UInt8 = 18
    static let capture: UInt8 = 22
  }

  static let headerSize = 8

  var tag: UInt8
  var payload: Data

  func encoded() -> Data {
    let length = UInt32(payload.count)
    return Data([tag]) + withUnsafeBytes(of: length.littleEndian) { Data($0) } + Data(count: 3) + payload
  }

  static func next(_ buffer: inout Data) -> ZmxMessage? {
    guard buffer.count >= headerSize else { return nil }
    let header = [UInt8](buffer.prefix(headerSize))
    let length = header[1...4].reversed().reduce(0) { $0 << 8 | Int($1) }
    guard buffer.count >= headerSize + length else { return nil }
    let payload = Data(buffer.dropFirst(headerSize).prefix(length))
    buffer = Data(buffer.dropFirst(headerSize + length))
    return ZmxMessage(tag: header[0], payload: payload)
  }
}

nonisolated enum DeviceWatchFrameProblem: Error, Equatable {
  case unknownFrame(UInt8)
  case tooLarge(Int)
}

nonisolated extension DeviceWatchFrame {
  static let headerSize = 5
  static let largestPayload = 16 * 1024 * 1024

  static func next(_ buffer: inout Data) throws(DeviceWatchFrameProblem) -> (DeviceWatchFrame, Data)? {
    guard buffer.count >= headerSize else { return nil }
    let header = [UInt8](buffer.prefix(headerSize))
    guard let frame = DeviceWatchFrame(rawValue: header[0]) else { throw .unknownFrame(header[0]) }
    let length = header[1...4].reduce(0) { $0 << 8 | Int($1) }
    guard length <= largestPayload else { throw .tooLarge(length) }
    guard buffer.count >= headerSize + length else { return nil }
    let payload = Data(buffer.dropFirst(headerSize).prefix(length))
    buffer = Data(buffer.dropFirst(headerSize + length))
    return (frame, payload)
  }
}
