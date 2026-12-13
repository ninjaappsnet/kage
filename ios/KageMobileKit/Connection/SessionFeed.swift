import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// The frames of one watched session, read from the Mac only as fast as they are taken.
final class SessionFeed: Sendable {
  private struct State {
    var reader = SessionFrameReader()
    var consumer: CheckedContinuation<SessionFrame?, any Error>?
    var isOpening = false
    var channel: (any Channel)?
    var dropped: (any Error)?
    var outcome: Result<SessionFrame?, any Error>?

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

    private mutating func answer() -> Result<SessionFrame?, any Error>? {
      if let outcome { return outcome }
      do {
        guard let frame = try reader.next() else {
          outcome = dropped.map { .failure($0) }
          return outcome
        }
        if frame == .ended { outcome = .success(nil) }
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
    case answer(CheckedContinuation<SessionFrame?, any Error>, Result<SessionFrame?, any Error>)
  }

  private let command: String
  private let connection: HeldConnection
  private let state = Mutex(State())

  init(_ request: DeviceGateRequest, over connection: HeldConnection) {
    command = request.command
    self.connection = connection
  }

  deinit { state.withLock { $0.channel }?.close(promise: nil) }

  nonisolated(nonsending) func next() async throws -> SessionFrame? {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { consumer in
        update(askingForMore: true) { state in
          precondition(state.consumer == nil, "Only one task can read a watch.")
          state.consumer = consumer
        }
      }
    } onCancel: {
      update { $0.outcome = .failure(CancellationError()) }
    }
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
        try channel.pipeline.syncOperations.addHandler(SessionFeedHandler(command: command, feed: self))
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

private final class SessionFeedHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private static let longestReason = 1_024

  private let command: String
  private weak let feed: SessionFeed?
  private var reason = Data()
  private var exitStatus = 0

  init(command: String, feed: SessionFeed) {
    self.command = command
    self.feed = feed
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    context.read()
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(let bytes) = message.data else { return }
    if message.type == .channel {
      feed?.received(bytes)
    } else {
      reason.append(contentsOf: bytes.readableBytesView.prefix(Self.longestReason - reason.count))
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
    feed?.dropped(exitStatus == 0 ? KageSSHError.closed : refusal)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }

  private var refusal: SessionWatchProblem {
    .refused(
      exitStatus: exitStatus,
      reason: (String(bytes: reason, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
  }
}
