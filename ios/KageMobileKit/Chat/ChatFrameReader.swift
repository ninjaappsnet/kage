import Foundation
import NIOCore

/// Reads the frames of a chat channel, one JSON line each. A line is read only once its end has come.
struct ChatFrameReader: FrameReader {
  private static let lineEnd = UInt8(ascii: "\n")

  private var buffer = ByteBuffer()
  private var searched = 0

  mutating func append(_ bytes: inout ByteBuffer) {
    buffer.discardReadBytes()
    buffer.writeBuffer(&bytes)
  }

  mutating func next() throws -> DeviceChatFrame? {
    let unread = buffer.readableBytesView
    guard let end = unread.dropFirst(searched).firstIndex(of: Self.lineEnd) else {
      searched = unread.count
      guard searched <= DeviceChatWire.longestLine else { throw SessionWatchProblem.unreadable }
      return nil
    }
    searched = 0
    let line = Data(unread[..<end])
    buffer.moveReaderIndex(forwardBy: line.count + 1)
    do { return try DeviceChatWire.frame(line) } catch { throw SessionWatchProblem.unreadable }
  }

  static func isLast(_ frame: DeviceChatFrame) -> Bool { frame == .ended }
}
