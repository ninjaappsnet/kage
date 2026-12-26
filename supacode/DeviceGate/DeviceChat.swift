import Darwin
import Foundation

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
  var silence = DeviceConnectionSilence.never

  private let input: Int32
  private let output: FileHandle
  private var buffer = Data()
  private var follower: DeviceChatFollower

  init(
    isRunning: @escaping () -> Bool, lookup: ClaudeConversationLookup, home: String,
    lastRow: DeviceChatLastRow? = nil, input: Int32, output: Int32, refused: @escaping () throws -> Void
  ) {
    self.isRunning = isRunning
    self.lookup = lookup
    self.refused = refused
    follower = DeviceChatFollower(home: home, lastRow: lastRow)
    self.input = input
    self.output = FileHandle(fileDescriptor: output, closeOnDealloc: false)
  }

  /// Says why there is no Claude to follow until there is one. Nil once there is.
  mutating func wait(for search: inout DeviceClaudeSearch) -> End? {
    var said: DeviceClaudeStart?
    while true {
      switch search.next(at: now()) {
      case .ready(let claude):
        isRunning = { claude.identity.isRunning }
        lookup = ClaudeConversationLookup(claude)
        return nil
      case .starting(let start) where start != said:
        guard send(.starting(start)) else { return .left }
        said = start
      case .starting: break
      }
      if let end = listen(for: Self.pollInterval) { return end }
    }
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
      case .refused(let nothing):
        try refused()
        guard send(nothing) else { return .left }
      case .ignored, .disturbed: break
      case .idle where isEnding:
        _ = send(.ended)
        return .ended
      case .idle: break
      }
      let waits = turn == .idle || turn == .disturbed
      if let end = listen(for: waits ? Self.pollInterval : .zero) { return end }
    }
  }

  private func send(_ frame: DeviceChatFrame) -> Bool {
    (try? output.write(contentsOf: DeviceChatWire.line(frame))) != nil
  }

  private mutating func listen(for time: Duration) -> End? {
    guard follower.asks.isEmpty || time > .zero else { return nil }
    var polled = [pollfd(fd: input, events: Int16(POLLIN), revents: 0)]
    guard let ready = silence.poll(&polled, device: 0, upTo: Int32(time / .milliseconds(1))) else { return .left }
    guard ready > 0 else { return nil }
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
