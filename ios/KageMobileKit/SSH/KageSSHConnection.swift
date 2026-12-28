import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// A logged-in SSH connection to a paired Mac. It carries any number of channels until it is closed.
public struct KageSSHConnection: Sendable {
  let channel: any Channel
  let commandLimit: TimeAmount
  let traffic = LinkTraffic()

  /// Runs one command on a channel of its own. Fails once nothing has moved on the connection for the command limit.
  func run(_ command: String, permit: SendPermit) async throws -> KageSSHOutput {
    try await run(command, permit: permit, unanswered: nil)
  }

  /// Also fails once nothing has come on the command's own channel for `unanswered`, whatever else moves. The input
  /// goes out once, right after the command, and neither does once the permit was withdrawn.
  func run(
    _ command: String, permit: SendPermit, unanswered: TimeAmount?, input: Data? = nil
  ) async throws -> KageSSHOutput {
    let outcome = FirstAnswer<KageSSHOutput>()
    let ownTraffic = LinkTraffic()
    let opened = openChannel { child in
      ownTraffic.listen(on: child).flatMapThrowing {
        try child.pipeline.syncOperations.addHandler(
          ExecHandler(command: command, input: input, permit: permit, outcome: outcome))
      }
    }
    opened.whenFailure { _ in outcome.fail(KageSSHError.closed) }
    let limits = silenceLimits(unanswered, on: ownTraffic) { outcome.fail(KageSSHError.noAnswer) }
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

  /// Run the action once nothing has moved on the connection for the command limit, or on a request's own channel
  /// for `unanswered`.
  func silenceLimits(
    _ unanswered: TimeAmount?, on ownTraffic: LinkTraffic, run action: @escaping @Sendable () -> Void
  ) -> [SilenceLimit] {
    let limits = [(commandLimit, traffic)] + (unanswered.map { [($0, ownTraffic)] } ?? [])
    return limits.map { limit, traffic in SilenceLimit(limit, on: traffic, run: action) }
  }

  /// macOS sometimes loses a close while bytes are still arriving, and the Mac then keeps the connection. Ending the
  /// sending side first prevents that. NIO's own `close(mode: .output)` waits for everything still to be written.
  public func close() {
    channel.eventLoop.execute { [channel] in
      if channel.isActive { Self.endSending(on: channel) }
      channel.close(promise: nil)
    }
  }

  private static func endSending(on channel: any Channel) {
    do {
      let reached: Void? = try channel.pipeline.syncOperations.withUnsafeTransportIfAvailable(
        of: NIOBSDSocket.Handle.self
      ) { _ = shutdown($0, SHUT_WR) }
      assert(reached != nil, "the connection has no socket")
    } catch {
      assertionFailure("the connection's socket can't be reached: \(error)")
    }
  }

  func openChannel(
    _ initializer: @escaping @Sendable (any Channel) -> EventLoopFuture<Void>
  ) -> EventLoopFuture<any Channel> {
    let opened = channel.eventLoop.makePromise(of: (any Channel).self)
    channel.eventLoop.execute {
      do {
        let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
        ssh.createChannel(opened) { [traffic] child, _ in traffic.listen(on: child).flatMap { initializer(child) } }
      } catch {
        opened.fail(error)
      }
    }
    return opened.futureResult
  }
}

/// Takes the first answer it is given and ignores the rest.
final class FirstAnswer<Value: Sendable>: Sendable {
  private let promise = KageSSH.answeringLoop.makePromise(of: Value.self)
  private let isDone = Mutex(false)

  var futureResult: EventLoopFuture<Value> { promise.futureResult }

  func succeed(_ value: Value) {
    if finishes() { promise.succeed(value) }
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

  static let longestErrors = 4_096

  private let command: String
  private let input: Data?
  private let permit: SendPermit
  private let outcome: FirstAnswer<KageSSHOutput>
  private var output = Data()
  private var errors = Data()
  private var exitStatus: Int?

  init(command: String, input: Data? = nil, permit: SendPermit, outcome: FirstAnswer<KageSSHOutput>) {
    self.command = command
    self.input = input
    self.permit = permit
    self.outcome = outcome
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in
      self.outcome.fail(KageSSHError.closed)
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    do {
      try permit.handOver {
        context.triggerUserOutboundEvent(
          SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
        guard let input else { return }
        context.writeAndFlush(
          wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: input)))), promise: nil)
      }
    } catch {
      outcome.fail(error)
    }
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(var buffer) = message.data, let bytes = buffer.readBytes(length: buffer.readableBytes)
    else { return }
    if message.type == .channel {
      output.append(contentsOf: bytes)
    } else if message.type == .stdErr {
      errors.append(contentsOf: bytes)
      if errors.count > Self.longestErrors { errors = Self.end(of: errors) }
    }
  }

  private static func end(of errors: Data) -> Data {
    let isInsideCharacter = { (byte: UInt8) in byte & 0b1100_0000 == 0b1000_0000 }
    return Data(errors.suffix(longestErrors).drop(while: isInsideCharacter))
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
    outcome.succeed(KageSSHOutput(exitStatus: exitStatus, output: output, errors: errors))
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    outcome.fail(KageSSHError.closed)
    context.close(promise: nil)
  }
}
