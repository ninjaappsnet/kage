import NIOCore
import NIOPosix
import NIOSSH
import Synchronization

final class HostDialer: Sendable {
  private struct State {
    var dial: HostDial
    var channels: [Int: [any Channel]] = [:]
    var loggedIn: (any Channel)?
    var logins: [Int: EventLoopPromise<NIOSSHUserAuthenticationOffer?>] = [:]
    var timers: [Scheduled<Void>] = []
  }

  private let endpoint: MacEndpoint
  private let key: NIOSSHPrivateKey
  private let limits: KageSSH.Limits
  private let threads: any EventLoopGroup
  private let willSign: @Sendable () -> Void
  private let connection: EventLoopPromise<KageSSHConnection>
  private let state: Mutex<State>

  init(
    _ endpoint: MacEndpoint, key: NIOSSHPrivateKey, limits: KageSSH.Limits, threads: any EventLoopGroup,
    willSign: @escaping @Sendable () -> Void
  ) {
    self.endpoint = endpoint
    self.key = key
    self.limits = limits
    self.threads = threads
    self.willSign = willSign
    connection = KageSSH.answeringLoop.makePromise()
    state = Mutex(State(dial: HostDial(addressCount: endpoint.addresses.count)))
  }

  func connect() async throws -> KageSSHConnection {
    try await withTaskCancellationHandler {
      startTimer(limits.find, .findDeadline)
      for (address, host) in endpoint.addresses.enumerated() { dial(host, as: address) }
      return try await connection.futureResult.get()
    } onCancel: {
      handle(.cancelled)
    }
  }

  func ended() async {
    for channel in state.withLock({ $0.channels.values.flatMap(\.self) }) { try? await channel.closeFuture.get() }
  }

  func handle(_ event: HostDial.Event) {
    for effect in state.withLock({ $0.dial.handle(event) }) { perform(effect) }
  }

  func maySend(from address: Int) -> Bool {
    let effects = state.withLock { $0.dial.handle(.sends(address)) }
    for effect in effects { perform(effect) }
    return effects.contains(.send(address))
  }

  func loggedIn(on channel: any Channel, at address: Int) {
    state.withLock { $0.loggedIn = channel }
    handle(.accepted(address))
  }

  func answer(_ promise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>, to event: HostDial.Event, of address: Int) {
    promise.futureResult.whenSuccess { [willSign] _ in willSign() }
    state.withLock { $0.logins[address] = promise }
    handle(event)
  }

  private func dial(_ host: String, as address: Int) {
    let pinned = endpoint.hostKeys.compactMap { try? NIOSSHPublicKey(openSSHPublicKey: $0) }
    ClientBootstrap(group: threads)
      .channelInitializer { channel in
        self.state.withLock { $0.channels[address, default: []].append(channel) }
        return channel.eventLoop.makeCompletedFuture {
          let ssh = NIOSSHHandler(
            role: .client(
              .init(
                userAuthDelegate: LoginDelegate(self, address: address),
                serverAuthDelegate: HostKeyDelegate(self, address: address, pinned: pinned))),
            allocator: channel.allocator, inboundChildChannelInitializer: nil)
          try channel.pipeline.syncOperations.addHandlers([
            SendGate(self, address: address), ssh, DialEvents(self, address: address),
          ])
        }
      }
      .connect(host: host, port: endpoint.port)
      .whenComplete { result in
        switch result {
        case .success(let channel): channel.closeFuture.whenComplete { _ in self.handle(.closed(address)) }
        case .failure: self.handle(.closed(address))
        }
      }
  }

  private func startTimer(_ limit: TimeAmount, _ event: HostDial.Event) {
    let timer = KageSSH.answeringLoop.scheduleTask(in: limit) { self.handle(event) }
    state.withLock { $0.timers.append(timer) }
  }

  private func perform(_ effect: HostDial.Effect) {
    switch effect {
    case .close(let address):
      let (channels, login) = state.withLock { ($0.channels[address] ?? [], $0.logins.removeValue(forKey: address)) }
      for channel in channels { channel.close(promise: nil) }
      login?.fail(KageSSHError.closed)

    case .offer(let address):
      startTimer(limits.login, .loginDeadline)
      state.withLock { $0.logins.removeValue(forKey: address) }?.succeed(
        NIOSSHUserAuthenticationOffer(
          username: endpoint.user, serviceName: "", offer: .privateKey(.init(privateKey: key))))

    case .send: break

    case .finish(let outcome):
      let (timers, loggedIn) = state.withLock { ($0.timers, $0.loggedIn) }
      for timer in timers { timer.cancel() }
      switch outcome {
      case .connected:
        guard let loggedIn else { return connection.fail(KageSSHError.closed) }
        connection.succeed(KageSSHConnection(channel: loggedIn, commandLimit: limits.command))
      case .failed(let error): connection.fail(error)
      case .cancelled: connection.fail(CancellationError())
      }
    }
  }
}

private final class HostKeyDelegate: NIOSSHClientServerAuthenticationDelegate {
  private let dialer: HostDialer
  private let address: Int
  private let pinned: [NIOSSHPublicKey]

  init(_ dialer: HostDialer, address: Int, pinned: [NIOSSHPublicKey]) {
    self.dialer = dialer
    self.address = address
    self.pinned = pinned
  }

  func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
    guard pinned.contains(hostKey) else { return validationCompletePromise.fail(KageSSHError.hostIdentityChanged) }
    dialer.handle(.pinnedKey(address))
    validationCompletePromise.succeed(())
  }
}

private final class LoginDelegate: NIOSSHClientUserAuthenticationDelegate {
  private let dialer: HostDialer
  private let address: Int
  private var asked = false

  init(_ dialer: HostDialer, address: Int) {
    self.dialer = dialer
    self.address = address
  }

  func nextAuthenticationType(
    availableMethods: NIOSSHAvailableUserAuthenticationMethods,
    nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
  ) {
    let event: HostDial.Event = asked ? .refusedLogin(address) : .asksForLogin(address)
    asked = true
    dialer.answer(nextChallengePromise, to: event, of: address)
  }
}

private final class SendGate: ChannelOutboundHandler {
  typealias OutboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private let dialer: HostDialer
  private let address: Int

  init(_ dialer: HostDialer, address: Int) {
    self.dialer = dialer
    self.address = address
  }

  func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
    guard dialer.maySend(from: address) else {
      promise?.fail(KageSSHError.closed)
      return
    }
    context.write(data, promise: promise)
  }
}

private final class DialEvents: ChannelInboundHandler {
  typealias InboundIn = Any

  private let dialer: HostDialer
  private let address: Int

  init(_ dialer: HostDialer, address: Int) {
    self.dialer = dialer
    self.address = address
  }

  func channelActive(context: ChannelHandlerContext) {
    dialer.handle(.connected(address))
    context.fireChannelActive()
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    if event is UserAuthSuccessEvent { dialer.loggedIn(on: context.channel, at: address) }
    context.fireUserInboundEventTriggered(event)
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    dialer.handle(KageSSHError.meansAnotherHostKey(error) ? .otherKey(address) : .fails(address))
    context.close(promise: nil)
  }
}
