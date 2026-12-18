import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// Puts the frames of a channel together from the bytes that come.
protocol FrameReader: Sendable {
  associatedtype Frame: Sendable

  init()
  mutating func append(_ bytes: inout ByteBuffer)
  mutating func next() throws -> Frame?
  static func isLast(_ frame: Frame) -> Bool
}

typealias SessionFeed = ChannelFeed<SessionFrameReader>

/// The frames of one channel, read from the Mac only as fast as they are taken.
final class ChannelFeed<Reader: FrameReader>: Sendable {
  typealias Frame = Reader.Frame

  private struct State {
    var reader = Reader()
    var unsent: [Data] = []
    var canSend = false
    var consumer: CheckedContinuation<Frame?, any Error>?
    var isOpening = false
    var channel: (any Channel)?
    var dropped: (any Error)?
    var outcome: Result<Frame?, any Error>?

    mutating func step() -> Step {
      guard let consumer else { return .wait }
      guard let answer = answer() else {
        defer { isOpening = true }
        return isOpening ? .read(channel) : .open
      }
      self.consumer = nil
      return .answer(consumer, answer)
    }

    mutating func channelToClose() -> (any Channel)? {
      guard outcome != nil else { return nil }
      defer { channel = nil }
      return channel
    }

    private mutating func answer() -> Result<Frame?, any Error>? {
      if let outcome { return outcome }
      do {
        guard let frame = try reader.next() else {
          outcome = dropped.map { .failure($0) }
          return outcome
        }
        if Reader.isLast(frame) { outcome = .success(nil) }
        return .success(frame)
      } catch {
        outcome = .failure(error)
        return outcome
      }
    }
  }

  private enum Step {
    case wait
    case open
    case read((any Channel)?)
    case answer(CheckedContinuation<Frame?, any Error>, Result<Frame?, any Error>)
  }

  private let command: String
  private let connection: HeldConnection
  private let state = Mutex(State())

  init(_ request: DeviceGateRequest, over connection: HeldConnection) {
    command = request.command
    self.connection = connection
  }

  deinit { state.withLock { $0.channel }?.close(promise: nil) }

  nonisolated(nonsending) func next() async throws -> Frame? {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { consumer in
        update(askingForMore: true) { state in
          precondition(state.consumer == nil, "Only one task can read a channel.")
          state.consumer = consumer
        }
      }
    } onCancel: {
      update { $0.outcome = .failure(CancellationError()) }
    }
  }

  /// Goes out in the order given, as soon as the channel is open.
  func send(_ bytes: Data) {
    let channel = state.withLock { state in
      state.unsent.append(bytes)
      return state.channel
    }
    channel?.eventLoop.execute { self.sendWaiting() }
  }

  fileprivate func opened() {
    state.withLock { $0.canSend = true }
    sendWaiting()
  }

  private func sendWaiting() {
    let (channel, waiting) = state.withLock { state -> ((any Channel)?, [Data]) in
      guard state.canSend else { return (nil, []) }
      defer { state.unsent = [] }
      return (state.channel, state.unsent)
    }
    guard let channel, !waiting.isEmpty else { return }
    for bytes in waiting {
      channel.write(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes))), promise: nil)
    }
    channel.flush()
  }

  func received(_ bytes: ByteBuffer) {
    update { state in
      var bytes = bytes
      state.reader.append(&bytes)
    }
  }

  func receivedAllThatCame() { update(askingForMore: true) { _ in } }

  func dropped(_ error: any Error) {
    update { state in
      state.dropped = state.dropped ?? error
      state.channel = nil
    }
  }

  private func update(askingForMore: Bool = false, _ change: (inout State) -> Void) {
    let (step, finished) = state.withLock { state in
      change(&state)
      return (state.step(), state.channelToClose())
    }
    finished?.close(promise: nil)
    switch step {
    case .wait: break
    case .open: open()
    case .read(let channel): if askingForMore { channel?.read() }
    case .answer(let consumer, let answer): consumer.resume(with: answer)
    }
  }

  private func open() {
    connection.value.openChannel { [weak self, command] channel in
      channel.eventLoop.makeCompletedFuture {
        guard let self, self.accepts(channel) else { throw CancellationError() }
        try channel.syncOptions?.setOption(ChannelOptions.autoRead, value: false)
        try channel.pipeline.syncOperations.addHandler(ChannelFeedHandler(command: command, feed: self))
      }
    }.whenFailure { [weak self] _ in self?.dropped(KageSSHError.closed) }
  }

  private func accepts(_ channel: any Channel) -> Bool {
    state.withLock { state in
      guard state.outcome == nil else { return false }
      state.channel = channel
      return true
    }
  }
}

private final class ChannelFeedHandler<Reader: FrameReader>: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let command: String
  private weak let feed: ChannelFeed<Reader>?
  private var reason = Data()
  private var exitStatus = 0

  init(command: String, feed: ChannelFeed<Reader>) {
    self.command = command
    self.feed = feed
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    feed?.opened()
    context.read()
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(let bytes) = message.data else { return }
    if message.type == .channel {
      feed?.received(bytes)
    } else {
      reason.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - reason.count))
    }
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    feed?.receivedAllThatCame()
    context.fireChannelReadComplete()
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    case is ChannelFailureEvent: context.close(promise: nil)
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    feed?.dropped(
      exitStatus == 0 ? KageSSHError.closed : SessionWatchProblem.refused(exitStatus: exitStatus, saying: reason))
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }
}
