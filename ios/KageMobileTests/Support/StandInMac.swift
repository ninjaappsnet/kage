import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Synchronization
import Testing

@testable import KageMobileKit

/// An SSH server that answers every command with the same bytes, and keeps everything an app sends it.
final class StandInMac: Sendable {
  let paired: PairedMac
  private let channel: any Channel
  private let talk = Talk()

  init(_ name: String) async throws {
    let key = NIOSSHPrivateKey(ed25519Key: .init())
    let talk = talk
    channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          let ssh = NIOSSHHandler(
            role: .server(.init(hostKeys: [key], userAuthDelegate: talk)), allocator: child.allocator,
            inboundChildChannelInitializer: { session, _ in
              session.eventLoop.makeCompletedFuture {
                try session.pipeline.syncOperations.addHandler(TalkHandler(talk))
              }
            })
          try child.pipeline.syncOperations.addHandler(ssh)
        }
      }
      .bind(host: LoopbackHost.address, port: 0)
      .get()
    let endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: try #require(channel.localAddress?.port), user: "someone",
      hostKeys: [String(openSSHPublicKey: key.publicKey)])
    paired = PairedMac(id: UUID(), macName: name, endpoint: endpoint, pairedAt: .now)
  }

  deinit { channel.close(promise: nil) }

  /// The commands, what came after them and the names it was logged in with.
  var received: Data { talk.state.withLock { $0.received } }
  var asked: Int { talk.state.withLock { $0.asked } }

  func answers(_ answer: Data) { talk.state.withLock { $0.answer = answer } }
}

private final class Talk: NIOSSHServerUserAuthenticationDelegate, Sendable {
  struct State {
    var answer = Data()
    var received = Data()
    var asked = 0
  }

  let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = .publicKey
  let state = Mutex(State())

  func hears(_ bytes: some Sequence<UInt8>) { state.withLock { $0.received.append(contentsOf: bytes) } }

  func requestReceived(
    request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
  ) {
    hears(request.username.utf8)
    responsePromise.succeed(.success)
  }
}

private final class TalkHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let talk: Talk

  init(_ talk: Talk) { self.talk = talk }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    guard let exec = event as? SSHChannelRequestEvent.ExecRequest else { return talk.hears("\(event)".utf8) }
    talk.hears(exec.command.utf8)
    let answer = talk.state.withLock { state in
      state.asked += 1
      return state.answer
    }
    let channel = context.channel
    channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: answer))), promise: nil)
    channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ExitStatus(exitStatus: 0)).whenComplete { _ in
      channel.close(promise: nil)
    }
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    guard case .byteBuffer(let buffer) = unwrapInboundIn(data).data else { return }
    talk.hears(buffer.readableBytesView)
  }
}
