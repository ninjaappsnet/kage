import NIOCore
import NIOSSH
import Synchronization

/// Closes a connection whose Mac sent nothing between one beat and the next. Each beat asks for a reply
/// by cancelling a port forwarding that doesn't exist, which sshd refuses without starting anything.
/// A question that waits behind what the app is sending has time as long as the Mac still takes bytes.
final class LinkHeartbeat: Sendable {
  private struct State {
    var hasHeard = true
    var sent = 0
    var taken = 0
    var wasBehind = false
  }

  static let interval: TimeAmount = .seconds(10)

  private let channel: any Channel
  private let state = Mutex(State())

  private init(_ channel: any Channel) { self.channel = channel }

  static func start(on channel: any Channel, every interval: TimeAmount) {
    let heartbeat = LinkHeartbeat(channel)
    channel.eventLoop.execute {
      try? channel.pipeline.syncOperations.addHandler(HeartbeatListener(heartbeat), position: .first)
    }
    let beats = KageSSH.answeringLoop.scheduleRepeatedTask(initialDelay: interval, delay: interval) { _ in
      channel.unacknowledgedBytes().whenSuccess { heartbeat.beat(unacknowledged: $0) }
    }
    channel.closeFuture.whenComplete { _ in beats.cancel() }
  }

  fileprivate func heard() { state.withLock { $0.hasHeard = true } }

  fileprivate func sent(_ count: Int) { state.withLock { $0.sent += count } }

  private func beat(unacknowledged: Int) {
    let isAlive = state.withLock { state in
      let taken = state.sent - unacknowledged
      defer { (state.hasHeard, state.taken, state.wasBehind) = (false, taken, unacknowledged > 0) }
      return state.hasHeard || (state.wasBehind && taken > state.taken)
    }
    guard isAlive else {
      SupaLogger("MacLink").warning("The Mac stopped answering; closing the connection.")
      return channel.close(promise: nil)
    }
    channel.eventLoop.execute { [channel] in
      try? channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
        .sendTCPForwardingRequest(.cancel(host: "", port: 0))
    }
  }
}

private final class HeartbeatListener: ChannelDuplexHandler {
  typealias InboundIn = ByteBuffer
  typealias OutboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private let heartbeat: LinkHeartbeat

  init(_ heartbeat: LinkHeartbeat) { self.heartbeat = heartbeat }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    heartbeat.heard()
    context.fireChannelRead(data)
  }

  func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
    let count = unwrapOutboundIn(data).readableBytes
    let written = promise ?? context.eventLoop.makePromise()
    written.futureResult.whenSuccess { [heartbeat] in heartbeat.sent(count) }
    context.write(data, promise: written)
  }
}
