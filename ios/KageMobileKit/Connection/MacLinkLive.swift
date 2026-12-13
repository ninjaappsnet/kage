import ComposableArchitecture
import NIOCore
import NIOPosix
import NIOSSH

extension MacLinkClient: DependencyKey {
  static let liveValue = MacLinkClient(open: { try await MacLink.open($0, key: $1) })
}

extension MacLink {
  /// Throws only after the connections it dialled have ended.
  static func open(
    _ endpoint: MacEndpoint, key: NIOSSHPrivateKey, limits: KageSSH.Limits = KageSSH.Limits(),
    heartbeat: TimeAmount = LinkHeartbeat.interval,
    threads: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton, willSign: @escaping @Sendable () -> Void = {}
  ) async throws -> MacLink {
    let dialer = HostDialer(endpoint, key: key, limits: limits, threads: threads, willSign: willSign)
    let connection: KageSSHConnection
    do {
      connection = try await dialer.connect()
    } catch {
      await dialer.ended()
      throw error
    }
    return try await adopt(connection, heartbeat: heartbeat)
  }

  static func adopt(_ connection: KageSSHConnection, heartbeat: TimeAmount) async throws -> MacLink {
    guard !Task.isCancelled else {
      await connection.end()
      throw CancellationError()
    }
    LinkHeartbeat.start(on: connection.channel, every: heartbeat)
    let held = HeldConnection(connection)
    return MacLink(
      run: { try await held.value.run($0.command) },
      watch: { session in
        let feed = SessionFeed(.watch(session: session), over: held)
        return AsyncThrowingStream { try await feed.next() }
      },
      close: { await held.value.end() },
      closed: { await connection.ended() })
  }
}

/// Closes its connection when nothing uses it any more.
final class HeldConnection: Sendable {
  let value: KageSSHConnection

  init(_ value: KageSSHConnection) { self.value = value }

  deinit { value.close() }
}

extension KageSSHConnection {
  fileprivate func end() async {
    close()
    await ended()
  }

  fileprivate func ended() async { _ = try? await channel.closeFuture.get() }
}
