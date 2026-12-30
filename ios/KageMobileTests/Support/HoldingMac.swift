import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Synchronization
import Testing

@testable import KageMobileKit

/// An SSH server that confirms a channel, lets a message in or reads on only when the test says so, and keeps what came
/// over each channel.
final class HoldingMac: Sendable {
  enum Stage: Hashable {
    /// The app has asked for a channel and the Mac hasn't confirmed it.
    case channel
    /// The app has named its command and the Mac hasn't said that it takes a message.
    case message
    /// The Mac reads nothing more of what the app sends.
    case input
  }

  struct Heard: Equatable {
    var command: String
    var input = Data()
  }

  let endpoint: MacEndpoint
  private let server: any Channel
  private let desk = Desk()

  init() async throws {
    let key = NIOSSHPrivateKey(ed25519Key: .init())
    let desk = desk
    server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .childChannelInitializer { connection in
        desk.state.withLock { $0.connections += 1 }
        connection.closeFuture.whenComplete { _ in desk.state.withLock { $0.ended += 1 } }
        return connection.eventLoop.makeCompletedFuture {
          let ssh = NIOSSHHandler(
            role: .server(.init(hostKeys: [key], userAuthDelegate: Welcoming())), allocator: connection.allocator,
            inboundChildChannelInitializer: { channel, _ in
              channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(DeskHandler(desk))
              }
              .flatMap {
                let confirmed = channel.eventLoop.makePromise(of: Void.self)
                desk.reach(.channel) { confirmed.succeed() }
                return confirmed.futureResult
              }
            })
          try connection.pipeline.syncOperations.addHandler(ssh)
        }
      }
      .bind(host: LoopbackHost.address, port: 0)
      .get()
    endpoint = MacEndpoint(
      addresses: [LoopbackHost.address], port: try #require(server.localAddress?.port), user: "someone",
      hostKeys: [String(openSSHPublicKey: key.publicKey)])
  }

  deinit { server.close(promise: nil) }

  /// What came over each channel, in the order of their commands.
  var heard: [Heard] { desk.state.withLock { $0.heard } }

  var connections: Int { desk.state.withLock { $0.connections } }
  /// Everything the app sent over a connection that ended was heard before.
  var connectionsEnded: Int { desk.state.withLock { $0.ended } }

  func hold(_ stage: Stage) { desk.state.withLock { _ = $0.holding.insert(stage) } }

  /// Returns once something stands at the stage that is held.
  func isReached(_ stage: Stage) async {
    await withCheckedContinuation { waiter in
      let isThere = desk.state.withLock { state in
        guard state.held[stage, default: []].isEmpty else { return true }
        state.waiters[stage, default: []].append(waiter)
        return false
      }
      if isThere { waiter.resume() }
    }
  }

  func letGo(_ stage: Stage) {
    let held = desk.state.withLock { state in
      state.holding.remove(stage)
      return state.held.removeValue(forKey: stage) ?? []
    }
    for proceed in held { proceed() }
  }

  func connect() async throws -> MacLink {
    let connection = try await KageSSH.connect(to: endpoint, key: NIOSSHPrivateKey(p256Key: .init()))
    return try await MacLink.adopt(connection, heartbeat: LinkHeartbeat.interval)
  }
}

private final class Desk: Sendable {
  struct State {
    var holding: Set<HoldingMac.Stage> = []
    var held: [HoldingMac.Stage: [@Sendable () -> Void]] = [:]
    var waiters: [HoldingMac.Stage: [CheckedContinuation<Void, Never>]] = [:]
    var heard: [HoldingMac.Heard] = []
    var connections = 0
    var ended = 0
  }

  let state = Mutex(State())

  func reach(_ stage: HoldingMac.Stage, _ proceed: @escaping @Sendable () -> Void) {
    let (goes, waiters) = state.withLock { state -> (Bool, [CheckedContinuation<Void, Never>]) in
      guard state.holding.contains(stage) else { return (true, []) }
      state.held[stage, default: []].append(proceed)
      return (false, state.waiters.removeValue(forKey: stage) ?? [])
    }
    if goes { proceed() }
    for waiter in waiters { waiter.resume() }
  }

  func hears(_ command: String) -> Int {
    state.withLock { state in
      state.heard.append(HoldingMac.Heard(command: command))
      return state.heard.count - 1
    }
  }

  func hears(_ bytes: ByteBuffer, on number: Int) -> Data {
    state.withLock { state in
      state.heard[number].input.append(contentsOf: bytes.readableBytesView)
      return state.heard[number].input
    }
  }
}

private struct Welcoming: NIOSSHServerUserAuthenticationDelegate {
  let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = .publicKey

  func requestReceived(
    request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
  ) { responsePromise.succeed(.success) }
}

private final class DeskHandler: ChannelDuplexHandler {
  typealias InboundIn = SSHChannelData
  typealias OutboundIn = SSHChannelData
  typealias OutboundOut = SSHChannelData

  private let desk: Desk
  private var number: Int?
  private var command = ""

  init(_ desk: Desk) { self.desk = desk }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { Issue.record($0) }
  }

  func read(context: ChannelHandlerContext) {
    guard number != nil else { return context.read() }
    let channel = NIOLoopBound(context, eventLoop: context.eventLoop)
    let loop = context.eventLoop
    desk.reach(.input) {
      if loop.inEventLoop { channel.value.read() } else { loop.execute { channel.value.read() } }
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exec as SSHChannelRequestEvent.ExecRequest:
      command = exec.command
      number = desk.hears(exec.command)
      context.triggerUserOutboundEvent(ChannelSuccessEvent(), promise: nil)
      answerTheCommand(on: context.channel)
    case ChannelEvent.inputClosed where command.hasPrefix("kage1 image"):
      Self.finish(context.channel, saying: Data("/tmp/photo\n".utf8))
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    guard case .byteBuffer(let bytes) = unwrapInboundIn(data).data, let number else { return }
    let input = desk.hears(bytes, on: number)
    guard input.last == UInt8(ascii: "\n") else { return }
    if command.hasPrefix("kage1 say"), let message = try? DeviceSayWire.message(input.dropLast()) {
      Self.finish(
        context.channel, saying: try? DeviceSayWire.line(.answered(id: message.id, outcome: .typedAndReturned)))
    } else if command.hasPrefix("kage1 answer") {
      Self.finish(context.channel, saying: AnswerSamples.reply(.sent).output)
    }
  }

  private func answerTheCommand(on channel: any Channel) {
    if command.hasPrefix("kage1 say") {
      desk.reach(.message) { Self.write(try? DeviceSayWire.line(.opened), to: channel) }
    } else if command.hasPrefix("kage1 type") {
      Self.write(Data([DeviceTypingSignal.opened.rawValue]), to: channel)
    } else if !command.hasPrefix("kage1 answer"), !command.hasPrefix("kage1 image") {
      Self.finish(channel, saying: Data("done\n".utf8))
    }
  }

  private static func write(_ answer: Data?, to channel: any Channel) {
    channel.writeAndFlush(
      SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: answer ?? Data()))), promise: nil)
  }

  private static func finish(_ channel: any Channel, saying answer: Data?) {
    write(answer, to: channel)
    channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ExitStatus(exitStatus: 0)).whenComplete { _ in
      channel.close(promise: nil)
    }
  }
}
