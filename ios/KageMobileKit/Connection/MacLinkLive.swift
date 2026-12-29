import ComposableArchitecture
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

extension MacLinkClient: DependencyKey {
  static let liveValue = MacLinkClient(open: { try await MacLink.open($0, key: $1) })
}

extension MacLink {
  /// How long one request on the typing connection waits while its own channel says nothing, whatever else moves.
  static let longestUnanswered: TimeAmount = .minutes(3)

  /// Throws only after the connections it dialled have ended.
  static func open(
    _ endpoint: MacEndpoint, key: NIOSSHPrivateKey, limits: KageSSH.Limits = KageSSH.Limits(),
    heartbeat: TimeAmount = LinkHeartbeat.interval, fileLimits: MacFilesChannel.Limits = MacFilesChannel.Limits(),
    unanswered: TimeAmount = longestUnanswered,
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
    return try await adopt(
      connection, heartbeat: heartbeat, fileLimits: fileLimits, unanswered: unanswered)
  }

  static func adopt(
    _ connection: KageSSHConnection, heartbeat: TimeAmount,
    fileLimits: MacFilesChannel.Limits = MacFilesChannel.Limits(),
    unanswered: TimeAmount = longestUnanswered
  ) async throws -> MacLink {
    guard !Task.isCancelled else {
      await connection.end()
      throw CancellationError()
    }
    LinkHeartbeat.start(on: connection.channel, every: heartbeat)
    connection.traffic.countReads(of: connection.channel)
    let held = HeldConnection(connection)
    let files = MacFilesSessions(held, limits: fileLimits)
    return MacLink(
      run: { request, permit in
        let isForTyping = request.action.neededAccess == .typing
        return try await held.value.run(request.command, permit: permit, unanswered: isForTyping ? unanswered : nil)
      },
      watch: { session in
        let feed = SessionFeed(.watch(session: session), over: held)
        return AsyncThrowingStream { try await feed.next() }
      },
      chat: { session, lastRow, reportsStart in
        let feed = ChannelFeed<ChatFrameReader>(
          .chat(session: session, lastRow: lastRow, reportsStart: reportsStart), over: held)
        return MacChat(
          frames: AsyncThrowingStream { try await feed.next() },
          ask: { ask in (try? DeviceChatWire.line(ask)).map(feed.send) })
      },
      close: { await held.value.end() },
      closed: { await connection.ended() },
      files: { files.files(of: .projects) },
      named: { files.files(of: .named(session: $0, $1)) },
      type: { session in
        MacAttachment(try await SessionTyping.open(session, over: held, unanswered: unanswered))
      },
      say: { session, message, permit in
        try await SessionSaying.say(message, to: session, over: held, permit: permit, unanswered: unanswered)
      },
      upload: { format, image, permit in
        try await ImageUpload.send(image, as: format, over: held, permit: permit, unanswered: unanswered)
      },
      traffic: { connection.traffic.count },
      requests: { session, listsCommands, listsChanges, tellsReasons, listsPlans, listsApprovals in
        let feed = ChannelFeed<ClaudeRequestsFrameReader>(
          .requests(
            session: session, listsCommands: listsCommands, listsChanges: listsChanges, tellsReasons: tellsReasons,
            listsPlans: listsPlans, listsApprovals: listsApprovals),
          over: held)
        return AsyncThrowingStream { try await feed.next() }
      },
      answer: { session, answer, permit in
        try await held.value.run(
          DeviceGateRequest.answer(session: session).command, permit: permit, unanswered: unanswered,
          input: try DeviceClaudeRequestsWire.line(answer))
      })
  }
}

extension MacAttachment {
  fileprivate init(_ typing: SessionTyping) {
    let ending = typing.ending
    self.init(
      write: { typing.write($0) }, close: { typing.close() },
      end: { (try? await ending.futureResult.get()) ?? .failed })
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
