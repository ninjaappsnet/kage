import Foundation
import NIOCore

/// Reads the whole lists of a `kage1 requests` channel, one JSON line each, once a line's end has come.
struct ClaudeRequestsFrameReader: FrameReader {
  private static let lineEnd = UInt8(ascii: "\n")

  private var buffer = ByteBuffer()
  private var searched = 0

  mutating func append(_ bytes: inout ByteBuffer) {
    buffer.discardReadBytes()
    buffer.writeBuffer(&bytes)
  }

  mutating func next() throws -> ClaudeRequestList? {
    let unread = buffer.readableBytesView
    guard let end = unread.dropFirst(searched).firstIndex(of: Self.lineEnd) else {
      searched = unread.count
      guard searched <= DeviceClaudeRequestsWire.longestList else { throw SessionWatchProblem.unreadable }
      return nil
    }
    searched = 0
    let line = Data(unread[..<end])
    buffer.moveReaderIndex(forwardBy: line.count + 1)
    do { return try DeviceClaudeRequestsWire.list(line) } catch { throw SessionWatchProblem.unreadable }
  }

  static func isLast(_ frame: ClaudeRequestList) -> Bool { false }
}
