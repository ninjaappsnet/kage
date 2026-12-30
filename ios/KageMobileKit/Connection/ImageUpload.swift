import Foundation
import NIOCore
import NIOSSH
import Synchronization

enum ImageSendProblem: LocalizedError, Equatable {
  case notAnImage
  case tooLarge

  var errorDescription: String? {
    switch self {
    case .notAnImage: "Kage can only send PNG, JPEG, HEIC, GIF and WebP images."
    case .tooLarge: "This image is over 25 MB, the most Kage can send."
    }
  }
}

extension DeviceImageFormat {
  /// The format these bytes are in, whatever the image is called.
  init?(content image: Data) {
    guard let format = Self.allCases.first(where: { DeviceImageInbox.isImage(image, $0) }) else { return nil }
    self = format
  }
}

enum ImageUpload {
  /// Sends an image with `kage1 image` and returns its path on the Mac. An upload the Mac takes nothing more of
  /// for the connection's command limit is given up, however long it has run; so is one the Mac has taken whole
  /// once nothing comes over the connection for that long, or once the image itself hasn't moved for
  /// `unanswered`, whatever else comes over the connection.
  static func send(
    _ image: Data, as format: DeviceImageFormat, over connection: HeldConnection, permit: SendPermit,
    unanswered: TimeAmount
  ) async throws -> String {
    guard image.count <= DeviceImageInbox.largestImage else { throw ImageSendProblem.tooLarge }
    guard DeviceImageFormat(content: image) == format else { throw ImageSendProblem.notAnImage }
    let saved = FirstAnswer<String>()
    let progress = ImageUploadProgress(unsent: image.count)
    let opened = connection.value.openChannel { channel in
      channel.eventLoop.makeCompletedFuture {
        try channel.pipeline.syncOperations.addHandler(
          ImageUploadHandler(
            command: DeviceGateRequest.image(format).command, image: ByteBuffer(bytes: image), permit: permit,
            saved: saved, progress: progress))
      }
    }
    opened.whenFailure { _ in saved.fail(KageSSHError.closed) }
    let looks = progress.lookRegularly(at: connection.value)
    let traffic = connection.value.traffic
    let giveUp: @Sendable () -> Void = { saved.fail(KageSSHError.noAnswer) }
    let limits = [
      SilenceLimit(connection.value.commandLimit, since: { progress.lastMoved(over: traffic) }, run: giveUp),
      SilenceLimit(unanswered, since: { progress.lastMoved }, run: giveUp),
    ]
    saved.futureResult.whenComplete { _ in
      looks.cancel()
      for limit in limits { limit.cancel() }
      opened.whenSuccess { $0.close(promise: nil) }
    }
    return try await withTaskCancellationHandler {
      try await saved.futureResult.get()
    } onCancel: {
      saved.fail(CancellationError())
    }
  }
}

/// How much of an image the Mac has yet to take, and when that last became less.
private final class ImageUploadProgress: Sendable {
  private struct State {
    let size: Int
    var unsent: Int
    var least: Int
    var moved = NIODeadline.now()

    var isBeingSent: Bool { unsent > 0 && unsent < size }
  }

  private static let looksPerLimit: Int64 = 20

  private let state: Mutex<State>

  init(unsent: Int) { state = Mutex(State(size: unsent, unsent: unsent, least: unsent)) }

  func sent(_ count: Int) {
    state.withLock { state in
      if state.unsent == state.size { state.moved = .now() }
      state.unsent -= count
    }
  }

  var lastMoved: NIODeadline { state.withLock { $0.moved } }

  func lookRegularly(at connection: KageSSHConnection) -> RepeatedTask {
    let pause = TimeAmount.nanoseconds(connection.commandLimit.nanoseconds / Self.looksPerLimit)
    return KageSSH.answeringLoop.scheduleRepeatedTask(initialDelay: pause, delay: pause) { _ in
      connection.channel.unacknowledgedBytes().whenSuccess {
        if self.hasMoved(unacknowledged: $0) { connection.traffic.moves() }
      }
    }
  }

  /// While the image is being sent, only what the Mac takes of it counts.
  func lastMoved(over traffic: LinkTraffic) -> NIODeadline {
    state.withLock { $0.isBeingSent ? $0.moved : max($0.moved, traffic.last) }
  }

  private func hasMoved(unacknowledged: Int) -> Bool {
    state.withLock { state in
      guard state.unsent + unacknowledged < state.least else { return false }
      state.least = state.unsent + unacknowledged
      state.moved = .now()
      return true
    }
  }
}

private final class ImageUploadHandler: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData
  typealias OutboundOut = SSHChannelData

  private static let pieceLength = 32_768

  private let command: String
  private let permit: SendPermit
  private let saved: FirstAnswer<String>
  private let progress: ImageUploadProgress
  private var image: ByteBuffer
  private var answer = Data()
  private var reason = Data()
  private var exitStatus: Int?

  init(
    command: String, image: ByteBuffer, permit: SendPermit, saved: FirstAnswer<String>, progress: ImageUploadProgress
  ) {
    self.command = command
    self.image = image
    self.permit = permit
    self.saved = saved
    self.progress = progress
  }

  func handlerAdded(context: ChannelHandlerContext) {
    context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { [saved] _ in
      saved.fail(KageSSHError.closed)
    }
  }

  func channelActive(context: ChannelHandlerContext) {
    do {
      try permit.handOver {
        context.triggerUserOutboundEvent(
          SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
      }
    } catch {
      saved.fail(error)
    }
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let message = unwrapInboundIn(data)
    guard case .byteBuffer(let bytes) = message.data else { return }
    if message.type == .channel {
      answer.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - answer.count))
    } else {
      reason.append(contentsOf: bytes.readableBytesView.prefix(SessionWatchProblem.longestReason - reason.count))
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case is ChannelSuccessEvent: sendNextPiece(context)
    case is ChannelFailureEvent: context.close(promise: nil)
    case let exit as SSHChannelRequestEvent.ExitStatus: exitStatus = exit.exitStatus
    default: context.fireUserInboundEventTriggered(event)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    switch exitStatus {
    case nil: saved.fail(KageSSHError.closed)
    case 0:
      if let path = Self.path(in: answer) { saved.succeed(path) } else { saved.fail(SessionWatchProblem.unreadable) }
    case .some(let status): saved.fail(SessionWatchProblem.refused(exitStatus: status, saying: reason))
    }
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }

  private func sendNextPiece(_ context: ChannelHandlerContext) {
    guard context.channel.isActive else { return }
    guard image.readableBytes > 0, let piece = image.readSlice(length: min(image.readableBytes, Self.pieceLength))
    else { return context.close(mode: .output, promise: nil) }
    let loop = context.eventLoop.assumeIsolated()
    do {
      try permit.handOver {
        progress.sent(piece.readableBytes)
        context.writeAndFlush(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(piece))))
          .assumeIsolated().whenSuccess {
            loop.execute { self.sendNextPiece(context) }
          }
      }
    } catch {
      saved.fail(error)
    }
  }

  private static func path(in answer: Data) -> String? {
    guard let path = String(bytes: answer, encoding: .utf8)?.trimmingCharacters(in: .newlines), path.hasPrefix("/"),
      !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return nil }
    return path
  }
}
