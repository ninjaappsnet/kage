import Foundation

nonisolated enum DeviceWatchFrame: UInt8, Sendable {
  case size = 1
  case output = 2
  case ended = 3

  func encoded(_ payload: Data) -> Data {
    let length = UInt32(payload.count)
    return Data([rawValue]) + withUnsafeBytes(of: length.bigEndian) { Data($0) } + payload
  }
}

nonisolated struct ZmxMessage: Equatable, Sendable {
  nonisolated enum Tag {
    static let output: UInt8 = 1
    static let info: UInt8 = 6
    static let history: UInt8 = 8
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
