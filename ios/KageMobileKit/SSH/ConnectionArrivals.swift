import NIOCore
import NIOSSH
import Synchronization

/// What has arrived of what the app asked for on one connection: everything on the channels it opened, and any
/// read larger than what sshd says of its own accord or to ``LinkHeartbeat`` (36 bytes a reply), because NIOSSH
/// drops what is still on the way for a channel the app has closed.
final class ConnectionArrivals: Sendable {
  static let largestReply = 1_024

  private let arrivals = Mutex((count: 0, last: NIODeadline.now()))

  var count: Int { arrivals.withLock { $0.count } }
  fileprivate var last: NIODeadline { arrivals.withLock { $0.last } }

  func listen(on channel: any Channel) -> EventLoopFuture<Void> {
    channel.eventLoop.makeCompletedFuture {
      try channel.pipeline.syncOperations.addHandler(ArrivalListener(self))
    }
  }

  func countReads(of connection: any Channel) {
    connection.eventLoop.execute {
      try? connection.pipeline.syncOperations.addHandler(LargeReadListener(self), position: .first)
    }
  }

  func read(_ byteCount: Int) {
    if byteCount > Self.largestReply { arrived() }
  }

  fileprivate func arrived() {
    arrivals.withLock { arrivals in
      arrivals.count += 1
      arrivals.last = .now()
    }
  }
}

private final class ArrivalListener: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let arrivals: ConnectionArrivals

  init(_ arrivals: ConnectionArrivals) { self.arrivals = arrivals }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    arrivals.arrived()
    context.fireChannelRead(data)
  }
}

private final class LargeReadListener: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer

  private let arrivals: ConnectionArrivals

  init(_ arrivals: ConnectionArrivals) { self.arrivals = arrivals }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    arrivals.read(unwrapInboundIn(data).readableBytes)
    context.fireChannelRead(data)
  }
}

/// Runs its action once, when nothing has arrived on the connection for as long as the limit.
final class SilenceLimit: Sendable {
  private struct Wait {
    var isOver = false
    var timer: Scheduled<Void>?
  }

  private let limit: TimeAmount
  private let arrivals: ConnectionArrivals
  private let action: @Sendable () -> Void
  private let began = NIODeadline.now()
  private let wait = Mutex(Wait())

  init(_ limit: TimeAmount, on arrivals: ConnectionArrivals, _ action: @escaping @Sendable () -> Void) {
    self.limit = limit
    self.arrivals = arrivals
    self.action = action
    schedule()
  }

  func cancel() {
    wait.withLock { wait in
      wait.isOver = true
      wait.timer?.cancel()
    }
  }

  private var due: NIODeadline { max(began, arrivals.last) + limit }

  private func schedule() {
    wait.withLock { wait in
      guard !wait.isOver else { return }
      wait.timer = KageSSH.answeringLoop.scheduleTask(deadline: due) { self.check() }
    }
  }

  private func check() {
    guard due <= .now() else { return schedule() }
    action()
  }
}
