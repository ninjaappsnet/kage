import Foundation
import NIOCore
import NIOSSH
import Synchronization

/// One `kage1 files` or `kage1 named` channel: requests go out after the greeting was answered, and answers are
/// matched by id.
/// The Mac answers one request after the other, so a request nobody waits for any more ends the channel
/// unless another one still waits.
final class MacFilesChannel: Sendable {
  struct Limits: Sendable {
    var silence: TimeAmount = .seconds(30)
    var ownSilence: TimeAmount = .minutes(3)
    var longestLine = 32 << 20
  }

  static let lineEnd = UInt8(ascii: "\n")
  private static let greetingID = 0

  private typealias Answered = @Sendable (Result<Data, any Error>) -> Void

  private struct State {
    var channel: (any Channel)?
    var isGreeted = false
    var lastID = MacFilesChannel.greetingID
    var unsent: [Int: Data] = [:]
    var waiting: [Int: Answered] = [:]
    var silences: [SilenceLimit] = []
    var end: (any Error)?

    mutating func answered(_ id: Int) -> Answered? {
      defer { if waiting.isEmpty { stopTiming() } }
      return waiting.removeValue(forKey: id)
    }

    mutating func stopTiming() {
      for silence in silences { silence.cancel() }
      silences = []
    }
  }

  private enum Sending {
    case refused(any Error)
    case now(any Channel)
    case afterGreeting
  }

  let limits: Limits
  private let command: String
  private let traffic: LinkTraffic
  private let ownTraffic = LinkTraffic()
  private let state = Mutex(State())
  private let decoding = DispatchQueue(label: "net.ninjaapps.kage.mobile.files")

  init(_ request: DeviceGateRequest, limits: Limits, traffic: LinkTraffic) {
    command = request.command
    self.limits = limits
    self.traffic = traffic
  }

  deinit { state.withLock { $0.channel }?.close(promise: nil) }

  var isOver: Bool { state.withLock { $0.end != nil } }

  fileprivate var isAwaited: Bool { state.withLock { !$0.isGreeted || !$0.waiting.isEmpty } }

  func start(over connection: KageSSHConnection) {
    connection.openChannel { [weak self, command, ownTraffic] channel in
      ownTraffic.listen(on: channel).flatMapThrowing {
        guard let self, self.accepts(channel) else { throw CancellationError() }
        try channel.syncOptions?.setOption(ChannelOptions.autoRead, value: false)
        let greeting = try MacFilesRequest.hello.line(id: Self.greetingID)
        try channel.pipeline.syncOperations.addHandler(
          MacFilesHandler(command: command, greeting: greeting, files: self))
      }
    }.whenFailure { [weak self] _ in self?.end(KageSSHError.closed) }
  }

  func ask(_ request: MacFilesRequest, of source: MacFilesSource) async throws -> Data {
    let id = state.withLock { state in
      state.lastID += 1
      return state.lastID
    }
    let line = try request.line(id: id, of: source)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { answer in send(line, id: id) { answer.resume(with: $0) } }
    } onCancel: {
      giveUp(id)
    }
  }

  fileprivate func received(_ line: Data) { decoding.async { [weak self] in self?.take(line) } }

  fileprivate func ended(_ error: any Error) { decoding.async { [weak self] in self?.end(error) } }

  private func accepts(_ channel: any Channel) -> Bool {
    state.withLock { state in
      guard state.end == nil else { return false }
      state.channel = channel
      return true
    }
  }

  private func send(_ line: Data, id: Int, _ answered: @escaping Answered) {
    let sending = state.withLock { state -> Sending in
      if Task.isCancelled { return .refused(CancellationError()) }
      if let end = state.end { return .refused(end) }
      state.waiting[id] = answered
      state.stopTiming()
      state.silences = [(limits.silence, traffic), (limits.ownSilence, ownTraffic)].map { limit, traffic in
        SilenceLimit(limit, on: traffic) { [weak self] in self?.end(KageSSHError.noAnswer) }
      }
      guard state.isGreeted, let channel = state.channel else {
        state.unsent[id] = line
        return .afterGreeting
      }
      return .now(channel)
    }
    switch sending {
    case .refused(let error): return answered(.failure(error))
    case .now(let channel): channel.ask([line])
    case .afterGreeting: break
    }
  }

  private func take(_ line: Data) {
    guard let id = try? RemoteFileWire.decode(RemoteFileLineHeader.self, from: line).id else {
      return end(MacFilesProblem.unreadable)
    }
    guard id != Self.greetingID else { return greeted(line) }
    state.withLock { $0.answered(id) }?(.success(line))
  }

  private func greeted(_ line: Data) {
    let answer = try? RemoteFileWire.decode(RemoteFileResponse<RemoteFileHelloResult>.self, from: line)
    guard let version = answer?.result?.protocolVersion else { return end(MacFilesProblem.unreadable) }
    guard version == RemoteFileWire.protocolVersion else { return end(MacFilesProblem.anotherProtocol) }
    let (channel, lines) = state.withLock { state in
      defer { state.unsent = [:] }
      state.isGreeted = true
      return (state.channel, state.unsent.sorted { $0.key < $1.key }.map(\.value))
    }
    channel?.ask(lines)
  }

  private func giveUp(_ id: Int) {
    let (answered, isUseless) = state.withLock { state in
      state.unsent[id] = nil
      let answered = state.answered(id)
      return (answered, answered != nil && state.waiting.isEmpty)
    }
    if isUseless { end(KageSSHError.closed) }
    answered?(.failure(CancellationError()))
  }

  private func end(_ error: any Error) {
    let (channel, waiting) = state.withLock { state in
      guard state.end == nil else { return ((any Channel)?.none, [Answered]()) }
      state.end = error
      defer {
        state.channel = nil
        state.stopTiming()
        state.waiting = [:]
        state.unsent = [:]
      }
      return (state.channel, Array(state.waiting.values))
    }
    channel?.close(promise: nil)
    for answered in waiting { answered(.failure(error)) }
  }
}

extension Channel {
  fileprivate func ask(_ lines: [Data]) {
    for line in lines {
      writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: line))), promise: nil)
    }
    read()
  }
}

private final class MacFilesHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData
  typealias OutboundOut = SSHChannelData

  private static let longestReason = 1_024

  private let command: String
  private let greeting: Data
  private weak let files: MacFilesChannel?
  private var line = Data()
  private var reason = Data()
  private var exitStatus = 0

  init(command: String, greeting: Data, files: MacFilesChannel) {
    self.command = command
    self.greeting = greeting
    self.files = files
  }

  func channelActive(context: ChannelHandlerContext) {
    context.triggerUserOutboundEvent(
      SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    context.writeAndFlush(
      wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: greeting)))), promise: nil)
    context.read()
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(let bytes) = message.data else { return }
    guard message.type == .channel else {
      return reason.append(contentsOf: bytes.readableBytesView.prefix(Self.longestReason - reason.count))
    }
    var rest = bytes.readableBytesView[...]
    while let end = rest.firstIndex(of: MacFilesChannel.lineEnd) {
      line.append(contentsOf: rest[..<end])
      rest = rest[rest.index(after: end)...]
      files?.received(line)
      line = Data()
    }
    line.append(contentsOf: rest)
    guard let files, line.count > files.limits.longestLine else { return }
    line = Data()
    files.ended(MacFilesProblem.unreadable)
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    if files?.isAwaited == true { context.read() }
    context.fireChannelReadComplete()
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    case is ChannelFailureEvent: context.close(promise: nil)
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    files?.ended(exitStatus == 0 ? KageSSHError.closed : refusal)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }

  private var refusal: MacFilesProblem {
    .refused(
      exitStatus: exitStatus,
      reason: (String(bytes: reason, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
  }
}
