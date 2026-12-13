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

  init(port: Int = 0, answeringLoginsAfter delay: TimeAmount = .zero, acceptingLogins: Bool = true) async throws {
    let key = NIOSSHPrivateKey(ed25519Key: .init())
    hostKey = String(openSSHPublicKey: key.publicKey)
    let answering = Answering(after: delay, with: acceptingLogins ? .success : .failure)
    self.answering = answering
    channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          let ssh = NIOSSHHandler(
            role: .server(.init(hostKeys: [key], userAuthDelegate: answering)), allocator: child.allocator,
            inboundChildChannelInitializer: nil)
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
