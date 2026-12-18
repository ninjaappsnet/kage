import Foundation
import NIOCore

struct SessionFrameReader: FrameReader {
  private var buffer = ByteBuffer()

  mutating func append(_ bytes: inout ByteBuffer) {
    buffer.discardReadBytes()
    buffer.writeBuffer(&bytes)
  }

  mutating func next() throws(SessionWatchProblem) -> SessionFrame? {
    let start = buffer.readerIndex
    guard let header = buffer.getBytes(at: start, length: DeviceWatchFrame.headerSize),
      let length = buffer.getInteger(at: start + DeviceWatchFrame.headerSize - 4, as: UInt32.self)
    else { return nil }
    if let empty = try Self.frame(in: Data(header)) {
      buffer.moveReaderIndex(forwardBy: header.count)
      return empty
    }
    guard let whole = buffer.readBytes(length: header.count + Int(length)) else { return nil }
    return try Self.frame(in: Data(whole))
  }

  static func isLast(_ frame: SessionFrame) -> Bool { frame == .ended }

  private static func frame(in bytes: Data) throws(SessionWatchProblem) -> SessionFrame? {
    var bytes = bytes
    let next: (kind: DeviceWatchFrame, payload: Data)?
    do { next = try DeviceWatchFrame.next(&bytes) } catch { throw .unreadable }
    guard let next else { return nil }
    switch next.kind {
    case .screen:
      guard let screen = DeviceWatchScreen(payload: next.payload) else { throw .unreadable }
      return .screen(screen)
    case .output: return .output(next.payload)
    case .ended: return .ended
    }
  }
}
