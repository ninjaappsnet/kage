import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// One `kage1 attach` on a typing connection. It closes when nothing holds it any more.
final class SessionAttach: Sendable {
  private struct State {
    var channel: (any Channel)?
    var isClosed = false
  }

  let ending = FirstAnswer<MacAttachment.End>()
  private let opening = FirstAnswer<Void>()
  private let connection: HeldConnection
  private let state = Mutex(State())

  private init(over connection: HeldConnection) { self.connection = connection }

  deinit { close() }

  /// Returns once the Mac shows the session, and throws what the Mac says when it doesn't, or that it said nothing
  /// for `unanswered`. A session that is open has no limit.
  static func open(
    _ session: String, _ size: TerminalSize, over connection: HeldConnection, unanswered: TimeAmount
  ) async throws -> SessionAttach {
    let attach = SessionAttach(over: connection)
    attach.ask(DeviceGateRequest.attach(session: session).command, size, unanswered)
    do {
      try await withTaskCancellationHandler {
        try await attach.opening.futureResult.get()
        try Task.checkCancellation()
      } onCancel: {
        attach.opening.fail(CancellationError())
      }
    } catch {
      attach.close()
      throw error
    }
    return attach
  }

  func write(_ input: Data) -> Bool {
    state.withLock { state in
      guard let channel = state.channel, channel.isActive, channel.isWritable else { return false }
      let message = SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: input)))
      channel.writeAndFlush(message, promise: nil)
      return true
    }
  }

  func resize(_ size: TerminalSize) {
    let change = SSHChannelRequestEvent.WindowChangeRequest(
      terminalCharacterWidth: size.columns, terminalRowHeight: size.rows, terminalPixelWidth: 0,
      terminalPixelHeight: 0)
    state.withLock { $0.channel }?.triggerUserOutboundEvent(change, promise: nil)
  }

  func close() {
    let channel = state.withLock { state in
      defer { state = State(isClosed: true) }
      return state.channel
    }
    ending.succeed(.ended)
    channel?.close(promise: nil)
  }

  private func ask(_ command: String, _ size: TerminalSize, _ unanswered: TimeAmount) {
    let ownTraffic = LinkTraffic()
    let limits = connection.value.silenceLimits(unanswered, on: ownTraffic) { [opening] in
      opening.fail(KageSSHError.noAnswer)
    }
    opening.futureResult.whenComplete { _ in
      for limit in limits { limit.cancel() }
    }
    connection.value.openChannel { [weak self, opening, ending] channel in
      ownTraffic.listen(on: channel).flatMapThrowing {
        guard let self, self.accepts(channel) else { throw CancellationError() }
        try channel.pipeline.syncOperations.addHandler(
          SessionAttachHandler(command: command, size: size, opening: opening, ending: ending))
      }
    }.whenFailure { [opening, ending] _ in
      opening.fail(KageSSHError.closed)
      ending.succeed(.failed)
    }
  }

  private func accepts(_ channel: any Channel) -> Bool {
    state.withLock { state in
      guard !state.isClosed else { return false }
      state.channel = channel
      return true
    }
  }
}

private final class SessionAttachHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  /// zmx clears the screen before it shows a session, and prints anything else only when it shows none.
  private static let shown = Data("\u{1B}[2J\u{1B}[H".utf8)

  private let command: String
  private let size: TerminalSize
  private let opening: FirstAnswer<Void>
  private let ending: FirstAnswer<MacAttachment.End>
  private var answer: Data? = Data()
  private var exitStatus: Int?

  init(
    command: String, size: TerminalSize, opening: FirstAnswer<Void>, ending: FirstAnswer<MacAttachment.End>
  ) {
    self.command = command
    self.size = size
    self.opening = opening
    self.ending = ending
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { [opening] _ in
      opening.fail(KageSSHError.closed)
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.PseudoTerminalRequest(
        wantReply: false, term: "xterm-256color", terminalCharacterWidth: size.columns,
        terminalRowHeight: size.rows, terminalPixelWidth: 0, terminalPixelHeight: 0,
        terminalModes: SSHTerminalModes([:])),
      promise: nil)
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    guard var answer, case .byteBuffer(let bytes) = unwrapInboundIn(data).data else { return }
    answer.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - answer.count))
    self.answer = answer
    guard let shown = answer.range(of: Self.shown) else { return }
    self.answer = nil
    if shown.lowerBound == answer.startIndex {
      opening.succeed(())
    } else {
      opening.fail(SessionWatchProblem.unreadable)
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    case is ChannelFailureEvent: context.close(promise: nil)
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    if let exitStatus {
      opening.fail(SessionWatchProblem.refused(exitStatus: exitStatus, saying: answer ?? Data()))
    } else {
      opening.fail(KageSSHError.closed)
    }
    ending.succeed(exitStatus == 0 ? .ended : .failed)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }
}
