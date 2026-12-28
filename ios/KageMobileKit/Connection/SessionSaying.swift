import Foundation
import NIOCore
import NIOSSH

/// One message over a `kage1 say` channel of its own, which closes with the answer.
enum SessionSaying {
  /// Returns the gate's answer, or its refusal when it took no message. Throws TypingActionProblem.notReached as long
  /// as the message was never handed to the connection.
  static func say(
    _ message: DeviceSayMessage, to session: String, over connection: HeldConnection, permit: SendPermit,
    unanswered: TimeAmount
  ) async throws -> KageSSHOutput {
    let line = try DeviceSayWire.line(message)
    let outcome = FirstAnswer<KageSSHOutput>()
    let (opening, answering) = (LinkTraffic(), LinkTraffic())
    let limits = connection.value.silenceLimits(unanswered, on: opening) {
      outcome.fail(SessionSayingHandler.notReached(KageSSHError.noAnswer))
    }
    let opened = connection.value.openChannel { channel in
      channel.eventLoop.makeCompletedFuture {
        try channel.pipeline.syncOperations.addHandler(
          SessionSayingHandler(
            command: DeviceGateRequest.say(session: session).command, line: line, permit: permit, outcome: outcome,
            willSend: {
              for limit in limits { limit.cancel() }
              answering.moves()
              let limit = SilenceLimit(unanswered, on: answering) { outcome.fail(KageSSHError.noAnswer) }
              outcome.futureResult.whenComplete { _ in limit.cancel() }
            }))
      }
    }
    opened.whenFailure { _ in outcome.fail(SessionSayingHandler.notReached(KageSSHError.closed)) }
    outcome.futureResult.whenComplete { _ in
      for limit in limits { limit.cancel() }
      opened.whenSuccess { $0.close(promise: nil) }
    }
    return try await withTaskCancellationHandler {
      try await outcome.futureResult.get()
    } onCancel: {
      outcome.fail(CancellationError())
    }
  }
}

private final class SessionSayingHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData
  typealias OutboundOut = SSHChannelData

  private static let lineEnd = UInt8(ascii: "\n")

  private let command: String
  private let line: Data
  private let permit: SendPermit
  private let outcome: FirstAnswer<KageSSHOutput>
  private let willSend: () -> Void
  private var hasSent = false
  private var received = Data()
  private var errors = Data()
  private var exitStatus: Int?

  init(
    command: String, line: Data, permit: SendPermit, outcome: FirstAnswer<KageSSHOutput>,
    willSend: @escaping () -> Void
  ) {
    self.command = command
    self.line = line
    self.permit = permit
    self.outcome = outcome
    self.willSend = willSend
  }

  static func notReached(_ error: KageSSHError) -> TypingActionProblem {
    .notReached(error.errorDescription ?? DeviceGateRefusal.failed.message)
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { [outcome] _ in
      outcome.fail(Self.notReached(.closed))
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    handOver {
      context.triggerUserOutboundEvent(
        SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    }
    context.fireChannelActive()
  }

  private func handOver(_ write: () -> Void) {
    do { try permit.handOver(write) } catch { outcome.fail(error) }
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(let bytes) = message.data else { return }
    guard message.type == .channel else {
      errors.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - errors.count))
      return
    }
    received.append(contentsOf: bytes.readableBytesView)
    while let end = received.firstIndex(of: Self.lineEnd) {
      let line = Data(received[..<end])
      received = Data(received[(end + 1)...])
      take(line, context)
    }
    if received.count > DeviceSayWire.longestLine { context.close(promise: nil) }
  }

  private func take(_ line: Data, _ context: ChannelHandlerContext) {
    switch try? DeviceSayWire.frame(line) {
    case .opened where !hasSent:
      handOver {
        hasSent = true
        willSend()
        let message = SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: self.line)))
        context.writeAndFlush(wrapOutboundOut(message), promise: nil)
      }
    case .answered: outcome.succeed(KageSSHOutput(exitStatus: 0, output: line))
    case .opened, nil: break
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
    if hasSent {
      outcome.fail(KageSSHError.closed)
    } else if let exitStatus, exitStatus != 0 {
      outcome.succeed(KageSSHOutput(exitStatus: exitStatus, output: Data(), errors: errors))
    } else {
      outcome.fail(Self.notReached(.closed))
    }
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }
}
