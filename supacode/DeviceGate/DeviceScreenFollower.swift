import Foundation

nonisolated struct DeviceTerminalSize: Hashable, Sendable {
  var rows = 0
  var columns = 0
}

nonisolated struct DeviceScreenParts: Sendable {
  var plain: Data
  var history: Data
  var visible: Data

  func joined(rows: Int) -> Data {
    let shown = plain.isEmpty ? 0 : Self.lineCount(visible)
    let above = Self.lineCount(history) - shown
    guard rows > 0, above > 0, !history.isEmpty,
      history.count + visible.count < Self.largestContent
    else { return visible }
    let push = String(repeating: "\r\n", count: max(0, min(above, rows - shown)))
    let clear = "\u{1B}[0m\u{1B}[?2026l\u{1B}[?6l\u{1B}[?69l\u{1B}[r\u{1B}[\(rows);1H\(push)\u{1B}[H\u{1B}[J"
    return history + Data(clear.utf8) + visible
  }

  static func latest(_ text: Data, lines: Int) -> Data {
    let fitting = latest(text)
    var (start, end) = (fitting.endIndex, fitting.endIndex)
    for _ in 0..<lines {
      guard let feed = fitting.range(of: lineFeed, options: .backwards, in: fitting.startIndex..<end) else {
        return fitting
      }
      (start, end) = (feed.upperBound, feed.lowerBound)
    }
    return Data(fitting[start...])
  }

  static func latest(_ text: Data) -> Data {
    guard text.count > largestContent else { return text }
    let window = text.suffix(largestContent + 1)
    return window.range(of: lineFeed).map { Data(window[$0.upperBound...]) } ?? Data()
  }

  static let largestContent = DeviceWatchFrame.largestPayload - (1 << 18)
  private static let lineFeed = Data([0x0A])

  private static func lineCount(_ text: Data) -> Int { text.count { $0 == 0x0A } + 1 }
}

nonisolated struct DeviceScreenFollower: Hashable, Sendable {
  typealias SizeReader = (pid_t) -> DeviceTerminalSize?

  nonisolated enum Step: Equatable, Sendable {
    case ask(ZmxMessage)
    case show(DeviceWatchFrame, Data)
  }

  private nonisolated enum Phase: Hashable, Sendable {
    case starting
    case asking
    case following
    case settling
  }

  private nonisolated enum Captures: Hashable, Sendable {
    case unknown
    case supported
    case missing
  }

  static let historyRows: UInt32 = 2000
  static let standstill = Duration.milliseconds(250)
  static let sizeCheckInterval = Duration.seconds(1)

  private static let mostDropped = DeviceScreenParts.largestContent / 4 * 5
  private static let plain: UInt8 = 0
  private static let styled: UInt8 = 1
  private static let showNow = Data("\u{1B}[?2026l".utf8)
  private static let info = ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data())
  private static let wholeHistory = ZmxMessage(tag: ZmxMessage.Tag.history, payload: Data([styled]))
  private static let captureRequests = [
    capture(plain, historyRows: 0), capture(styled, historyRows: historyRows), capture(styled, historyRows: 0),
  ]

  private(set) var deadline: ContinuousClock.Instant?
  private(set) var dropped = Data()
  private var phase = Phase.starting
  private var captures = Captures.unknown
  private var shell: pid_t?
  private var size = DeviceTerminalSize()
  private var received: [Data] = []
  private var isTorn = false
  private var hasShownScreen = false
  private var tracker = DeviceEscapeTracker()
  private var shownCertainty = DeviceEscapeTracker.Certainty.unknown

  func start() -> [Step] { [.ask(Self.info)] }

  mutating func receive(_ message: ZmxMessage, at now: ContinuousClock.Instant, sizeOf: SizeReader) -> [Step] {
    switch message.tag {
    case ZmxMessage.Tag.info: receiveInfo(message.payload, sizeOf)
    case ZmxMessage.Tag.capture: receivePart(message.payload, now, sizeOf)
    case ZmxMessage.Tag.history:
      show(DeviceScreenParts.latest(message.payload, lines: Int(Self.historyRows)), now, sizeOf)
    case ZmxMessage.Tag.output: receiveOutput(message.payload, now, sizeOf)
    default: []
    }
  }

  mutating func tick(at now: ContinuousClock.Instant, sizeOf: SizeReader) -> [Step] {
    guard let deadline, now >= deadline else { return [] }
    let current = read(sizeOf)
    guard current == size else { return settle(at: current, now) }
    if phase == .settling { return ask() }
    self.deadline = now.advanced(by: Self.sizeCheckInterval)
    return []
  }

  func end() -> [Step] {
    let lastWords = DeviceScreenParts.latest(dropped)
    return (lastWords.isEmpty ? [] : [.show(.output, lastWords)]) + [.show(.ended, Data())]
  }

  private mutating func receiveInfo(_ payload: Data, _ sizeOf: SizeReader) -> [Step] {
    if phase == .starting {
      shell = Self.processID(payload)
      size = read(sizeOf)
      return ask()
    }
    guard phase == .asking, captures == .unknown else { return [] }
    captures = .missing
    return [.ask(Self.wholeHistory)]
  }

  private mutating func receivePart(_ part: Data, _ now: ContinuousClock.Instant, _ sizeOf: SizeReader) -> [Step] {
    captures = .supported
    received.append(part)
    guard received.count == Self.captureRequests.count else { return [] }
    let parts = DeviceScreenParts(plain: received[0], history: received[1], visible: received[2])
    return show(isTorn ? parts.visible : parts.joined(rows: size.rows), now, sizeOf)
  }

  private mutating func receiveOutput(_ output: Data, _ now: ContinuousClock.Instant, _ sizeOf: SizeReader) -> [Step] {
    tracker.consume(output)
    isTorn = isTorn || !received.isEmpty
    guard phase == .following else {
      drop(output)
      return []
    }
    let current = read(sizeOf)
    guard current == size, tracker.certainty == shownCertainty, !tracker.leftAlternateScreen else {
      drop(output)
      return settle(at: current, now)
    }
    return [.show(.output, output)]
  }

  private mutating func drop(_ output: Data) {
    guard hasShownScreen else { return }
    dropped += output
    if dropped.count > Self.mostDropped { dropped = DeviceScreenParts.latest(dropped) }
  }

  private mutating func ask() -> [Step] {
    phase = .asking
    deadline = nil
    received = []
    isTorn = false
    switch captures {
    case .unknown: return (Self.captureRequests + [Self.info]).map(Step.ask)
    case .supported: return Self.captureRequests.map(Step.ask)
    case .missing: return [.ask(Self.wholeHistory)]
    }
  }

  private mutating func settle(at current: DeviceTerminalSize, _ now: ContinuousClock.Instant) -> [Step] {
    phase = .settling
    size = current
    deadline = now.advanced(by: Self.standstill)
    return []
  }

  private mutating func show(_ content: Data, _ now: ContinuousClock.Instant, _ sizeOf: SizeReader) -> [Step] {
    let current = read(sizeOf)
    guard current == size else { return settle(at: current, now) }
    phase = .following
    deadline = now.advanced(by: Self.sizeCheckInterval)
    shownCertainty = tracker.certainty
    hasShownScreen = true
    dropped = Data()
    let screen = DeviceWatchScreen(
      rows: size.rows, columns: size.columns, content: content + Self.showNow + tracker.unfinished)
    return [.show(.screen, screen.payload)]
  }

  private func read(_ sizeOf: SizeReader) -> DeviceTerminalSize { shell.flatMap(sizeOf) ?? size }

  private static func capture(_ format: UInt8, historyRows: UInt32) -> ZmxMessage {
    let rows = withUnsafeBytes(of: historyRows.littleEndian) { Data($0) }
    return ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data([format]) + rows + Data(count: 3))
  }

  private static func processID(_ info: Data) -> pid_t? {
    guard info.count >= 12 else { return nil }
    return [UInt8](info)[8..<12].reversed().reduce(0) { $0 << 8 | pid_t($1) }
  }
}
