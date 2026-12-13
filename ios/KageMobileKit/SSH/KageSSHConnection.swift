import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// A logged-in SSH connection to a paired Mac. It carries any number of channels until it is closed.
public struct KageSSHConnection: Sendable {
  let channel: any Channel
  let commandLimit: TimeAmount
  let arrivals = ConnectionArrivals()

  /// Runs one command on a channel of its own. Fails once the connection has brought nothing for the command limit.
  public func run(_ command: String) async throws -> KageSSHOutput {
    let outcome = CommandOutcome(KageSSH.answeringLoop.makePromise())
    let opened = openChannel { child in
      child.eventLoop.makeCompletedFuture {
        try child.pipeline.syncOperations.addHandler(ExecHandler(command: command, outcome: outcome))
      }
    }
    opened.whenFailure { _ in outcome.fail(KageSSHError.closed) }
    let limit = SilenceLimit(commandLimit, on: arrivals) { outcome.fail(KageSSHError.noAnswer) }
    outcome.futureResult.whenComplete { _ in
      limit.cancel()
      opened.whenSuccess { $0.close(promise: nil) }
    }
    return try await withTaskCancellationHandler {
      try await outcome.futureResult.get()
    } onCancel: {
      outcome.fail(CancellationError())
    }
  }

  public func close() { channel.close(promise: nil) }

  func openChannel(
    _ initializer: @escaping @Sendable (any Channel) -> EventLoopFuture<Void>
  ) -> EventLoopFuture<any Channel> {
    let opened = channel.eventLoop.makePromise(of: (any Channel).self)
    channel.eventLoop.execute {
      do {
        let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
        ssh.createChannel(opened) { [arrivals] child, _ in arrivals.listen(on: child).flatMap { initializer(child) } }
      } catch {
        opened.fail(error)
      }
    }
    return opened.futureResult
  }
}

final class CommandOutcome: Sendable {
  private let promise: EventLoopPromise<KageSSHOutput>
  private let isDone = Mutex(false)

  init(_ promise: EventLoopPromise<KageSSHOutput>) { self.promise = promise }

  var futureResult: EventLoopFuture<KageSSHOutput> { promise.futureResult }

  func succeed(_ output: KageSSHOutput) {
    if finishes() { promise.succeed(output) }
  }

  func fail(_ error: any Error) {
    if finishes() { promise.fail(error) }
  }

  private func finishes() -> Bool {
    isDone.withLock { isDone in
      defer { isDone = true }
      return !isDone
    }
  }
}

final class ExecHandler: ChannelDuplexHandler {
  typealias InboundIn = SSHChannelData
  typealias InboundOut = Never
  typealias OutboundIn = Never
  typealias OutboundOut = SSHChannelData

  private let command: String
  private let outcome: CommandOutcome
  private var output = Data()
  private var exitStatus: Int?

  init(command: String, outcome: CommandOutcome) {
    self.command = command
    self.outcome = outcome
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in
      self.outcome.fail(KageSSHError.closed)
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard message.type == .channel, case .byteBuffer(var buffer) = message.data,
      let bytes = buffer.readBytes(length: buffer.readableBytes)
    else { return }
    output.append(contentsOf: bytes)
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    case is ChannelFailureEvent: outcome.fail(KageSSHError.closed)
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    guard let exitStatus else { return outcome.fail(KageSSHError.closed) }
    outcome.succeed(KageSSHOutput(exitStatus: exitStatus, output: output))
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    outcome.fail(KageSSHError.closed)
    context.close(promise: nil)
  }
}
