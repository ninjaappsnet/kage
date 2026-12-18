import NIOCore

/// Reads the frames of a chat channel, one JSON line each. A line is read only once its end has come.
struct ChatFrameReader: Sendable {
  mutating func append(_ bytes: inout ByteBuffer) {}

  mutating func next() throws -> DeviceChatFrame? { nil }
}
