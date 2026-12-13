import NIOCore
import NIOPosix
import NIOSSH
import Synchronization
import Testing

final class FakeMac: Sendable {
  let hostKey: String
  let port: Int

  private let channel: any Channel
  private let answering: Answering

  convenience init(
    port: Int = 0, answeringLoginsAfter delay: TimeAmount = .zero, acceptingLogins: Bool = true
  ) async throws {
    try await self.init(port: port, answering: Answering(after: delay, with: acceptingLogins ? .success : .failure))
  }

  convenience init(writing count: Int, every interval: TimeAmount) async throws {
    try await self.init(
      port: 0, answering: Answering(after: .zero, with: .success), output: SlowOutput(count: count, interval: interval))
  }

  convenience init(breakingLogins: Bool) async throws {
    try await self.init(port: 0, answering: Answering(after: .zero, with: .success), breaksLogins: breakingLogins)
  }

  private init(
    port: Int, answering: Answering, output: SlowOutput? = nil, breaksLogins: Bool = false
  ) async throws {
    let key = NIOSSHPrivateKey(ed25519Key: .init())
    hostKey = String(openSSHPublicKey: key.publicKey)
    self.answering = answering
    channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          let ssh = NIOSSHHandler(
            role: .server(
              .init(
                hostKeys: [key],
                userAuthDelegate: breaksLogins ? BreakingLogins(answering, on: child) : answering,
                globalRequestDelegate: output.map { _ in SilentOnGlobalRequests(until: child.closeFuture) })),
            allocator: child.allocator,
            inboundChildChannelInitializer: output.map { output in
              { session, _ in
                session.eventLoop.makeCompletedFuture {
                  try session.pipeline.syncOperations.addHandler(SlowOutputHandler(output))
                }
              }
            })
          try child.pipeline.syncOperations.addHandler(ssh)
        }
      }
      .bind(host: LoopbackHost.address, port: port)
      .get()
    self.port = try #require(channel.localAddress?.port)
  }

  deinit { channel.close(promise: nil) }

  func stop() async throws { try await channel.close() }

  var logins: [String] { answering.logins.withLock { $0 } }
}

private final class Answering: NIOSSHServerUserAuthenticationDelegate, Sendable {
  let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = .publicKey
  let logins = Mutex<[String]>([])
  private let delay: TimeAmount
  private let answer: NIOSSHUserAuthenticationOutcome

  init(after delay: TimeAmount, with answer: NIOSSHUserAuthenticationOutcome) {
    self.delay = delay
    self.answer = answer
  }

  func requestReceived(
    request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
  ) {
    logins.withLock { $0.append(request.username) }
    responsePromise.futureResult.eventLoop.scheduleTask(in: delay) { [answer] in
      responsePromise.succeed(answer)
    }
  }
}

private final class BreakingLogins: NIOSSHServerUserAuthenticationDelegate {
  let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = .publicKey
  private let answering: Answering
  private let connection: any Channel

  init(_ answering: Answering, on connection: any Channel) {
    self.answering = answering
    self.connection = connection
  }

  func requestReceived(
    request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
  ) {
    answering.logins.withLock { $0.append(request.username) }
    connection.closeFuture.whenComplete { _ in responsePromise.fail(ChannelError.eof) }
    let resetting = (connection as? any SocketOptionProvider)?.setSoLinger(linger(l_onoff: 1, l_linger: 0))
    resetting?.whenComplete { [connection] _ in connection.close(promise: nil) }
  }
}

private struct SlowOutput: Sendable {
  let count: Int
  let interval: TimeAmount

  func write(_ left: Int, to channel: any Channel) {
    guard left > 0 else {
      return channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ExitStatus(exitStatus: 0)).whenComplete { _ in
        channel.close(promise: nil)
      }
    }
    channel.eventLoop.scheduleTask(in: interval) {
      channel.writeAndFlush(
        SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: [1]))), promise: nil)
      write(left - 1, to: channel)
    }
  }
}

private final class SlowOutputHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let output: SlowOutput

  init(_ output: SlowOutput) { self.output = output }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    if event is SSHChannelRequestEvent.ExecRequest { output.write(output.count, to: context.channel) }
  }
}

private final class SilentOnGlobalRequests: GlobalRequestDelegate {
  private let ended: EventLoopFuture<Void>

  init(until ended: EventLoopFuture<Void>) { self.ended = ended }

  func tcpForwardingRequest(
    _: GlobalRequest.TCPForwardingRequest, handler: NIOSSHHandler,
    promise: EventLoopPromise<GlobalRequest.TCPForwardingResponse>
  ) {
    ended.whenComplete { _ in promise.fail(ChannelError.eof) }
  }
}
