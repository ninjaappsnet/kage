import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated final class ScriptedZmx: Sendable {
  enum Reaction: Sendable {
    case reply([ZmxMessage])
    case replyAndFlood([ZmxMessage], ZmxMessage)
    case replyAndHangUp([ZmxMessage])
  }

  typealias React = @Sendable (_ message: ZmxMessage, _ earlier: [ZmxMessage]) -> Reaction

  private struct Connection {
    var client: Int32
    var earlier: [ZmxMessage] = []
    var buffer = Data()
    var flood: ZmxMessage?
    var floodsLeft = 1_000
  }

  let path: String
  private let folder: String
  private let listener: Int32
  private let connection = LockIsolated<Connection?>(nil)

  init(
    onHangUp: @escaping @Sendable () -> Void = {},
    react: @escaping React
  ) throws {
    folder = "/tmp/kgs-\(UUID().uuidString.prefix(8))"
    path = folder + "/s"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyMemory(from: $0) } }
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    let (listener, bound) = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { (listener, bind(listener, $0, length)) }
    }
    try #require(bound == 0 && listen(listener, 1) == 0)
    Thread.detachNewThread { [connection] in
      Self.serve(listener, connection, react)
      onHangUp()
    }
  }

  deinit {
    close(listener)
    try? FileManager.default.removeItem(atPath: folder)
  }

  func keepBusy() {
    connection.withValue { connection in
      guard let client = connection?.client, let flood = connection?.flood else { return }
      if Self.hasInput(client, within: 0) {
        connection?.flood = nil
      } else if connection?.floodsLeft == 0 {
        shutdown(client, SHUT_RDWR)
      } else {
        connection?.floodsLeft -= 1
        Self.write([flood], to: client)
      }
    }
  }

  private static func serve(
    _ listener: Int32, _ connection: LockIsolated<Connection?>, _ react: React
  ) {
    let client = accept(listener, nil, nil)
    guard client >= 0 else { return }
    var noSignal: Int32 = 1
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    connection.withValue { $0 = Connection(client: client) }
    while hasInput(client, within: 10_000), connection.withValue({ answer(&$0, react) }) {}
    connection.withValue {
      $0 = nil
      close(client)
    }
  }

  private static func answer(_ open: inout Connection?, _ react: React) -> Bool {
    guard var connection = open, let data = read(connection.client) else { return false }
    defer { open = connection }
    connection.flood = nil
    connection.buffer += data
    while let message = ZmxMessage.next(&connection.buffer) {
      switch react(message, connection.earlier) {
      case .reply(let replies): write(replies, to: connection.client)
      case .replyAndFlood(let replies, let flood):
        write(replies, to: connection.client)
        connection.flood = flood
      case .replyAndHangUp(let replies):
        write(replies, to: connection.client)
        return false
      }
      connection.earlier.append(message)
    }
    return true
  }

  private static func hasInput(_ client: Int32, within milliseconds: Int32) -> Bool {
    var polled = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
    return poll(&polled, 1, milliseconds) > 0
  }

  private static func read(_ client: Int32) -> Data? {
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    let count = chunk.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
    return count > 0 ? Data(chunk.prefix(count)) : nil
  }

  private static func write(_ messages: [ZmxMessage], to client: Int32) {
    let data = messages.reduce(Data()) { $0 + $1.encoded() }
    _ = data.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
  }
}

nonisolated extension DeviceSessionWatchTests {
  private func reply(to message: ZmxMessage, visible: String = "SCREEN") -> [ZmxMessage] {
    switch message.tag {
    case ZmxMessage.Tag.info: [ZmxMessage(tag: message.tag, payload: WatchBench.infoPayload)]
    case ZmxMessage.Tag.capture: [ZmxMessage(tag: message.tag, payload: Data(visible.utf8))]
    default: []
    }
  }

  private func output(_ text: String) -> ZmxMessage {
    ZmxMessage(tag: ZmxMessage.Tag.output, payload: Data(text.utf8))
  }

  private func frames(
    _ zmx: ScriptedZmx, step: Duration = .seconds(1), size: @escaping (_ isScreenShown: Bool) -> DeviceTerminalSize
  ) throws -> [(DeviceWatchFrame, Data)] {
    let file = zmx.path + "-frames"
    FileManager.default.createFile(atPath: file, contents: nil)
    let output = try FileHandle(forWritingTo: URL(filePath: file))
    let phone = Pipe()
    var watch = try DeviceSessionWatch(
      socketPath: zmx.path, input: phone.fileHandleForReading.fileDescriptor, output: output.fileDescriptor)
    var now = ContinuousClock.now
    watch.now = {
      zmx.keepBusy()
      now = now.advanced(by: step)
      return now
    }
    watch.terminalSize = { $0 == WatchBench.shell ? size(output.offsetInFile > 0) : nil }
    watch.run()
    try phone.fileHandleForWriting.close()
    var bytes = try Data(contentsOf: URL(filePath: file))
    var frames: [(DeviceWatchFrame, Data)] = []
    while let frame = try DeviceWatchFrame.next(&bytes) { frames.append(frame) }
    #expect(bytes.isEmpty)
    return frames
  }

  @Test(.timeLimit(.minutes(1)))
  func theLoopShowsTheScreenThenTheOutputThenTheEnd() throws {
    let zmx = try ScriptedZmx { message, earlier in
      let isFirst = earlier.isEmpty
      let isLast = message.tag == ZmxMessage.Tag.info && !isFirst
      let replies = self.reply(to: message)
      if isLast { return .replyAndHangUp(replies + [self.output("\r\n"), self.output(" ")]) }
      return .reply(isFirst ? [self.output("ab\u{1B}[3")] + replies : replies)
    }
    let frames = try frames(zmx) { _ in DeviceTerminalSize(rows: 5, columns: 20) }
    let screen = DeviceWatchScreen(
      rows: 5, columns: 20, content: Data(("SCREEN" + WatchBench.showNow + "\u{1B}[3").utf8))
    #expect(frames.map(\.0) == [.screen, .output, .output, .ended])
    #expect(frames.map(\.1) == [screen.payload, Data("\r\n".utf8), Data(" ".utf8), Data()])
  }

  @Test(.timeLimit(.minutes(1)))
  func theLoopSeesANewSizeWhileNothingArrives() throws {
    let zmx = try ScriptedZmx { message, earlier in
      let captures = earlier.count { $0.tag == ZmxMessage.Tag.capture }
      return captures == 5 ? .replyAndHangUp(self.reply(to: message)) : .reply(self.reply(to: message))
    }
    let frames = try frames(zmx) { DeviceTerminalSize(rows: $0 ? 9 : 5, columns: 20) }
    #expect(frames.map(\.0) == [.screen, .screen, .ended])
    #expect(frames.compactMap { DeviceWatchScreen(payload: $0.1)?.rows } == [5, 9])
  }

  @Test(.timeLimit(.minutes(1)))
  func theLoopAsksAgainThoughOutputNeverStops() throws {
    let zmx = try ScriptedZmx { message, earlier in
      let captures = earlier.count { $0.tag == ZmxMessage.Tag.capture }
      let replies = self.reply(to: message)
      if message.tag == ZmxMessage.Tag.info, captures == 3 {
        return .replyAndFlood(replies + [self.output("\u{1B}[m")], self.output("busy\r\n"))
      }
      return captures == 5 ? .replyAndHangUp(replies) : .reply(replies)
    }
    let frames = try frames(zmx, step: .milliseconds(1)) { _ in DeviceTerminalSize(rows: 5, columns: 20) }
    #expect(frames.filter { $0.0 == .screen }.count == 2)
    #expect(frames.last?.0 == .ended)
  }

  @Test(.timeLimit(.minutes(1)))
  func theLastWordsOfASessionReachThePhoneBeforeItsEnd() throws {
    let zmx = try ScriptedZmx { message, earlier in
      let captures = earlier.count { $0.tag == ZmxMessage.Tag.capture }
      let replies = self.reply(to: message)
      guard message.tag == ZmxMessage.Tag.info, captures == 3 else { return .reply(replies) }
      return .replyAndHangUp(replies + [self.output("\u{1B}[mLAST-"), self.output("WORDS\r\n")])
    }
    let frames = try frames(zmx, step: .milliseconds(1)) { _ in DeviceTerminalSize(rows: 5, columns: 20) }
    #expect(frames.map(\.0) == [.screen, .output, .ended])
    #expect(frames.dropFirst().first?.1 == Data("\u{1B}[mLAST-WORDS\r\n".utf8))
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionThatEndsWhileTheGateAsksIsReportedAsEnded() throws {
    let hasEnded = DispatchSemaphore(value: 0)
    let zmx = try ScriptedZmx(
      onHangUp: { hasEnded.signal() },
      react: { message, _ in
        .replyAndHangUp(self.reply(to: message))
      })
    let frames = try frames(zmx) { _ in
      #expect(hasEnded.wait(timeout: .now() + 10) == .success)
      hasEnded.signal()
      return DeviceTerminalSize(rows: 5, columns: 20)
    }
    #expect(frames.map(\.0) == [.ended])
  }

  @Test(
    arguments: [
      (nil, -1), (.zero, 0), (.milliseconds(-5), 0), (.microseconds(1), 1), (.milliseconds(250), 250),
      (.microseconds(999_001), 1000),
    ] as [(Duration?, Int32)])
  func theLoopSleepsUntilTheNextDeadline(_ left: Duration?, _ timeout: Int32) {
    let now = ContinuousClock.now
    #expect(DeviceSessionWatch.pollTimeout(until: left.map(now.advanced), from: now) == timeout)
  }
}

@MainActor
extension DeviceSessionWatchTests {
  @Test(.timeLimit(.minutes(2)))
  func aRealSessionThatChangesItsSizeSendsAFreshScreen() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let watch = try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", "view"],
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 watch \(DeviceGateHost.session)"]))
    defer { watch.stop() }
    #expect(await watch.waits(for: WatchBench.showNow))
    let viewer = try AttachedViewer(host: host, rows: 31, columns: 97)
    defer { viewer.stop() }
    #expect(await watch.waits(for: String(bytes: [0, 31, 0, 97], encoding: .utf8) ?? "-"))
    _ = try await host.zmx("send", DeviceGateHost.session, "after-the-resize\r")
    #expect(await watch.waits(for: "after-the-resize"))
    var bytes = watch.bytes
    var sizes: [String] = []
    while let (frame, payload) = try DeviceWatchFrame.next(&bytes) {
      guard frame == .screen, let screen = DeviceWatchScreen(payload: payload) else { continue }
      sizes.append("\(screen.rows) \(screen.columns)")
    }
    #expect(sizes.last == "31 97" && sizes.first != "31 97")
    #expect(try await host.terminalSize() == "31 97")
  }

  struct LastWords: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var command: String
    var shownFirst: String?
  }

  nonisolated static let lastWords = [
    LastWords(testDescription: "the first output after joining", command: "printf 'LAST-%s\\n' WORDS; exit\r"),
    LastWords(
      testDescription: "a program that leaves the alternate screen",
      command: "printf '\\033[?1049hFULL-%s' WORDS; read x; printf '\\033[?1049lLAST-%s\\n' WORDS; exit\r",
      shownFirst: "FULL-WORDS"),
  ]

  @Test(.timeLimit(.minutes(2)), arguments: lastWords)
  func aRealSessionsLastWordsReachThePhone(_ example: LastWords) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    _ = try await host.zmx("send", DeviceGateHost.session, "\u{4}")
    _ = try await host.zmx("send", DeviceGateHost.session, "printf 'READY-%s' NOW\r")
    var isReady = false
    for _ in 0..<200 where !isReady { isReady = try await host.screen().contains("READY-NOW") }
    try #require(isReady)
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let watch = try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", "view"],
      environment: host.processEnvironment(["SSH_ORIGINAL_COMMAND": "kage1 watch \(DeviceGateHost.session)"]))
    defer { watch.stop() }
    #expect(await watch.waits(for: WatchBench.showNow))
    _ = try await host.zmx("send", DeviceGateHost.session, example.command)
    if let first = example.shownFirst {
      #expect(await watch.waits(for: first))
      _ = try await host.zmx("send", DeviceGateHost.session, "\r")
    }
    #expect(await watch.waits(for: "LAST-WORDS"))
    _ = await watch.waits(for: "nothing more")
    #expect(await watch.exitStatus() == 0)
    var bytes = watch.bytes
    var kinds: [DeviceWatchFrame] = []
    while let (kind, _) = try DeviceWatchFrame.next(&bytes) { kinds.append(kind) }
    #expect(kinds.first == .screen && kinds.last == .ended)
    #expect(kinds.count { $0 == .ended } == 1)
  }
}

nonisolated final class AttachedViewer: Sendable {
  private let process: LockIsolated<Process>
  private let leader: FileHandle

  init(host: DeviceGateHost, rows: UInt16, columns: UInt16) throws {
    var (leader, follower): (Int32, Int32) = (-1, -1)
    var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
    try #require(openpty(&leader, &follower, nil, nil, &size) == 0)
    self.leader = FileHandle(fileDescriptor: leader, closeOnDealloc: true)
    let terminal = FileHandle(fileDescriptor: follower, closeOnDealloc: true)
    let process = Process()
    process.executableURL = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    process.arguments = ["attach", DeviceGateHost.session]
    process.environment = host.processEnvironment(["TERM": "xterm-256color"])
    process.standardInput = terminal
    process.standardOutput = terminal
    process.standardError = terminal
    self.leader.readabilityHandler = { if $0.availableData.isEmpty { $0.readabilityHandler = nil } }
    try process.run()
    self.process = LockIsolated(process)
  }

  func stop() {
    process.withValue { if $0.isRunning { $0.terminate() } }
    leader.readabilityHandler = nil
  }
}
