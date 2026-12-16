import Darwin
import NIOCore
import NIOSSH
import Synchronization

/// What has moved of what the app asked for on one connection: everything that arrived on the channels it opened,
/// what the Mac has taken of an image the app sends, and any read larger than what sshd says of its own accord or
/// to ``LinkHeartbeat`` (36 bytes a reply), because NIOSSH drops what is still on the way for a channel the app
/// has closed.
final class LinkTraffic: Sendable {
  static let largestReply = 1_024

  private let moved = Mutex((count: 0, last: NIODeadline.now()))

  var count: Int { moved.withLock { $0.count } }
  var last: NIODeadline { moved.withLock { $0.last } }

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
    if byteCount > Self.largestReply { moves() }
  }

  func moves() {
    moved.withLock { moved in
      moved.count += 1
      moved.last = .now()
    }
  }
}

private final class ArrivalListener: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let traffic: LinkTraffic

  init(_ traffic: LinkTraffic) { self.traffic = traffic }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    traffic.moves()
    context.fireChannelRead(data)
  }
}

private final class LargeReadListener: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer

  private let traffic: LinkTraffic

  init(_ traffic: LinkTraffic) { self.traffic = traffic }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    traffic.read(unwrapInboundIn(data).readableBytes)
    context.fireChannelRead(data)
  }
}

/// Runs its action once, when nothing has moved for as long as the limit.
final class SilenceLimit: Sendable {
  private struct Wait {
    var isOver = false
    var timer: Scheduled<Void>?
  }

  private let limit: TimeAmount
  private let lastMoved: @Sendable () -> NIODeadline
  private let action: @Sendable () -> Void
  private let began = NIODeadline.now()
  private let wait = Mutex(Wait())

  init(
    _ limit: TimeAmount, since lastMoved: @escaping @Sendable () -> NIODeadline,
    run action: @escaping @Sendable () -> Void
  ) {
    self.limit = limit
    self.lastMoved = lastMoved
    self.action = action
    schedule()
  }

  convenience init(_ limit: TimeAmount, on traffic: LinkTraffic, run action: @escaping @Sendable () -> Void) {
    self.init(limit, since: { traffic.last }, run: action)
  }

  func cancel() {
    wait.withLock { wait in
      wait.isOver = true
      wait.timer?.cancel()
    }
  }

  private var due: NIODeadline { max(began, lastMoved()) + limit }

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

extension Channel {
  /// Bytes handed to the network that the other side hasn't confirmed.
  func unacknowledgedBytes() -> EventLoopFuture<Int> {
    getOption(ChannelOptions.socketOption(.init(rawValue: SO_NWRITE))).map { Int($0) }
  }
}
