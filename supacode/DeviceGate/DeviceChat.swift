import Darwin
import Foundation

/// Serves `kage1 chat`: frames go out as they come up, requests come in on the same connection. It reads the
/// conversation's file only and has no connection to the session's terminal.
nonisolated struct DeviceChat {
  nonisolated enum End: Equatable, Sendable {
    case left
    case ended
    case malformed
  }

  static let pollInterval: Duration = .milliseconds(300)
  static let longestRequest = 64 << 10

  var isRunning: () -> Bool
  var lookup: ClaudeConversationLookup
  var refused: () throws -> Void
  var now: () -> ContinuousClock.Instant = { .now }

  private let input: Int32
  private let output: FileHandle
  private var buffer = Data()
  private var follower = DeviceChatFollower()

  init(
    isRunning: @escaping () -> Bool, lookup: ClaudeConversationLookup, input: Int32, output: Int32,
    refused: @escaping () throws -> Void
  ) {
    self.isRunning = isRunning
    self.lookup = lookup
    self.refused = refused
    self.input = input
    self.output = FileHandle(fileDescriptor: output, closeOnDealloc: false)
  }

  mutating func run() throws -> End {
    var isEnding = false
    while true {
      if !isEnding, !isRunning() {
        isEnding = true
        lookup.look(at: now(), isLast: true)
      }
      lookup.look(at: now())
      let turn = follower.turn(at: lookup.place)
      switch turn {
      case .send(let frame): guard send(frame) else { return .left }
      case .refused: try refused()
      case .ignored: break
      case .idle where isEnding:
        _ = send(.ended)
        return .ended
      case .idle: break
      }
      if let end = listen(for: turn == .idle ? Self.pollInterval : .zero) { return end }
    }
  }

  private func send(_ frame: DeviceChatFrame) -> Bool {
    (try? output.write(contentsOf: DeviceChatWire.line(frame))) != nil
  }

  /// Nothing more is read while requests wait, so a device can't pile them up here.
  private mutating func listen(for time: Duration) -> End? {
    guard follower.asks.isEmpty else { return nil }
    var polled = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
    guard poll(&polled, 1, Int32(time / .milliseconds(1))) > 0 else { return nil }
    var chunk = [UInt8](repeating: 0, count: Self.longestRequest)
    let count = Darwin.read(input, &chunk, chunk.count)
    if count < 0, errno == EINTR { return nil }
    guard count > 0 else { return .left }
    buffer += chunk.prefix(count)
    while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
      guard let ask = try? DeviceChatWire.ask(buffer[..<newline]) else { return .malformed }
      follower.receive(ask)
      buffer = Data(buffer[(newline + 1)...])
    }
    return buffer.count > Self.longestRequest ? .malformed : nil
  }
}
