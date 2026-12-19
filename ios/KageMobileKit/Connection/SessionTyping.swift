import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// One `kage1 type` on a typing connection. It closes when nothing holds it any more.
final class SessionTyping: Sendable {
  private struct State {
    var channel: (any Channel)?
    var isClosed = false
  }

  let ending = FirstAnswer<MacAttachment.End>()
  private let opening = FirstAnswer<Void>()
  private let connection: HeldConnection
  private let state = Mutex(State())

  private init(over connection: HeldConnection) { self.connection = connection }

  deinit { close() }

  /// Returns once the Mac says that the session takes input, and throws what the Mac says when it doesn't, or that it
  /// said nothing for `unanswered`. A session that is open has no limit.
  static func open(
    _ session: String, over connection: HeldConnection, unanswered: TimeAmount
  ) async throws -> SessionTyping {
    let typing = SessionTyping(over: connection)
    typing.ask(DeviceGateRequest.type(session: session).command, unanswered)
    do {
      try await withTaskCancellationHandler {
        try await typing.opening.futureResult.get()
        try Task.checkCancellation()
      } onCancel: {
        typing.opening.fail(CancellationError())
      }
    } catch {
      typing.close()
      throw error
    }
    return typing
  }

  func write(_ input: Data) -> Bool {
    state.withLock { state in
      guard let channel = state.channel, channel.isActive, channel.isWritable else { return false }
      let message = SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: input)))
      channel.writeAndFlush(message, promise: nil)
      return true
    }
  }

  func close() {
    let channel = state.withLock { state in
      defer { state = State(isClosed: true) }
      return state.channel
    }
    ending.succeed(.ended)
    channel?.close(promise: nil)
  }

  private func ask(_ command: String, _ unanswered: TimeAmount) {
    let ownTraffic = LinkTraffic()
    let limits = connection.value.silenceLimits(unanswered, on: ownTraffic) { [opening] in
      opening.fail(KageSSHError.noAnswer)
    }
    opening.futureResult.whenComplete { _ in
      for limit in limits { limit.cancel() }
    }
    connection.value.openChannel { [weak self, opening, ending] channel in
      ownTraffic.listen(on: channel).flatMapThrowing {
        guard let self, self.accepts(channel) else { throw CancellationError() }
        try channel.pipeline.syncOperations.addHandler(
          SessionTypingHandler(command: command, opening: opening, ending: ending))
      }
    }.whenFailure { [opening, ending] _ in
      opening.fail(KageSSHError.closed)
      ending.succeed(.failed)
    }
  }

  private func accepts(_ channel: any Channel) -> Bool {
    state.withLock { state in
      guard !state.isClosed else { return false }
      state.channel = channel
      return true
    }
  }
}

/// The Mac answers on the standard output and refuses on the standard error, where a login shell may write too.
private final class SessionTypingHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let command: String
  private let opening: FirstAnswer<Void>
  private let ending: FirstAnswer<MacAttachment.End>
  private var isAnswered = false
  private var errors = Data()
  private var exitStatus: Int?

  init(command: String, opening: FirstAnswer<Void>, ending: FirstAnswer<MacAttachment.End>) {
    self.command = command
    self.opening = opening
    self.ending = ending
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { [opening] _ in
      opening.fail(KageSSHError.closed)
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard !isAnswered, case .byteBuffer(let bytes) = message.data else { return }
    guard message.type == .channel else {
      errors.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - errors.count))
      return
    }
    guard let first = bytes.readableBytesView.first else { return }
    isAnswered = true
    if DeviceTypingSignal(rawValue: first) == .opened {
      opening.succeed(())
    } else {
      opening.fail(SessionWatchProblem.unreadable)
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    case is ChannelFailureEvent: context.close(promise: nil)
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    if let exitStatus {
      opening.fail(SessionWatchProblem.refused(exitStatus: exitStatus, saying: errors))
    } else {
      opening.fail(KageSSHError.closed)
    }
    ending.succeed(exitStatus == 0 ? .ended : .failed)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }
}
