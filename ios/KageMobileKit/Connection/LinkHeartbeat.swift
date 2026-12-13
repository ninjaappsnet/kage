import NIOCore
import NIOSSH
import Synchronization

/// Closes a connection whose Mac sent nothing between one beat and the next. Each beat asks for a reply
/// by cancelling a port forwarding that doesn't exist, which sshd refuses without starting anything.
final class LinkHeartbeat: Sendable {
  static let interval: TimeAmount = .seconds(10)

  private let channel: any Channel
  private let hasHeard = Mutex(true)

  private init(_ channel: any Channel) { self.channel = channel }

  static func start(on channel: any Channel, every interval: TimeAmount) {
    let heartbeat = LinkHeartbeat(channel)
    channel.eventLoop.execute {
      try? channel.pipeline.syncOperations.addHandler(HeartbeatListener(heartbeat), position: .first)
    }
    let beats = KageSSH.answeringLoop.scheduleRepeatedTask(initialDelay: interval, delay: interval) { _ in
      heartbeat.beat()
    }
    channel.closeFuture.whenComplete { _ in beats.cancel() }
  }

  fileprivate func heard() { hasHeard.withLock { $0 = true } }

  private func beat() {
    let isAlive = hasHeard.withLock { hasHeard in
      defer { hasHeard = false }
      return hasHeard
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

private final class HeartbeatListener: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer

  private let heartbeat: LinkHeartbeat

  init(_ heartbeat: LinkHeartbeat) { self.heartbeat = heartbeat }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    heartbeat.heard()
    context.fireChannelRead(data)
  }
}
