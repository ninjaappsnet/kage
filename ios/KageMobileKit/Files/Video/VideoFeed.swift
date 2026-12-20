import Foundation

/// Decides what is asked of the Mac for a video and which range of the player an answer is for. It does nothing
/// itself: every event says what is to be done. Its order of steps is modelled in formal/ios-named-video/.
struct VideoFeed: Hashable, Sendable {
  typealias RangeID = Int

  struct Ask: Hashable, Sendable {
    var number: Int
    var range: RangeID
    var bytes: Range<Int64>
  }

  enum Event: Sendable {
    case wanted(RangeID, Range<Int64>)
    case givenUp(RangeID)
    /// Connections are numbered as they come; a late word about an earlier one changes nothing.
    case connected(Int)
    case disconnected(Int)
    case arrived(number: Int, DeviceVideoPiece, took: Duration)
    case failed(number: Int, any Error)
    case pauseOver
    case closed
  }

  enum Step: Equatable, Sendable {
    case ask(Ask)
    case handOver(RangeID, Data)
    case finish(RangeID)
    /// The range gets nothing more, because the video is over.
    case refuse(RangeID)
    case pause
    case end(VideoEnd)
  }

  private struct Wanted: Hashable, Sendable {
    var next: Int64
    var end: Int64
    var lastServed = 0
  }

  private enum Phase: Hashable, Sendable {
    case playing
    case ended
    case closed
  }

  static let mostFailures = 3

  let size: Int64
  let version: String
  private var phase = Phase.playing
  private var wanted: [RangeID: Wanted] = [:]
  private var link: Int?
  private var lastLink = 0
  private var asked: Ask?
  private var asksSent = 0
  private var isPausing = false
  private var failures = 0
  private var pace = VideoPace()

  init(size: Int64, version: String) {
    (self.size, self.version) = (size, version)
  }

  var isOver: Bool { phase != .playing }

  mutating func take(_ event: Event) -> [Step] {
    let steps = steps(for: event)
    return steps + (nextAsk().map { [.ask($0)] } ?? [])
  }

  private mutating func steps(for event: Event) -> [Step] {
    switch event {
    case .wanted(let id, let bytes):
      guard phase == .playing else { return [.refuse(id)] }
      let inside = bytes.clamped(to: 0..<size)
      guard !inside.isEmpty else { return [.finish(id)] }
      wanted[id] = Wanted(next: inside.lowerBound, end: inside.upperBound)
      return []

    case .givenUp(let id):
      wanted[id] = nil
      return []

    case .connected(let number):
      guard number > lastLink else { return [] }
      (link, lastLink, failures) = (number, number, 0)
      forgetAsk()
      return []

    case .disconnected(let number):
      guard number >= lastLink else { return [] }
      (link, lastLink) = (nil, number)
      forgetAsk()
      return []

    case .arrived(let number, let piece, let took):
      return awaited(number).map { arrived(piece, for: $0, took: took) } ?? []

    case .failed(let number, let error):
      return awaited(number) == nil ? [] : failed(VideoEnd(error))

    case .pauseOver:
      isPausing = false
      return []

    case .closed:
      defer { phase = .closed }
      return refuseAll()
    }
  }

  /// Nil for an answer nobody waits for any more.
  private mutating func awaited(_ number: Int) -> Ask? {
    guard phase == .playing, let asked, asked.number == number else { return nil }
    self.asked = nil
    return asked
  }

  private mutating func arrived(_ piece: DeviceVideoPiece, for ask: Ask, took: Duration) -> [Step] {
    guard piece.offset == ask.bytes.lowerBound, piece.version == version, piece.size == size, !piece.data.isEmpty,
      piece.data.count <= ask.bytes.count
    else { return end(.mac(.fileChanged)) }
    failures = 0
    pace.learn(bytes: piece.data.count, of: ask.bytes.count, took: took)
    return handOver(piece.data, for: ask)
  }

  private mutating func failed(_ reason: VideoEnd) -> [Step] {
    failures += 1
    guard reason == .noAnswer, failures <= Self.mostFailures else { return end(reason) }
    isPausing = true
    return [.pause]
  }

  private mutating func handOver(_ data: Data, for ask: Ask) -> [Step] {
    guard var range = wanted[ask.range] else { return [] }
    range.next += Int64(data.count)
    range.lastServed = ask.number
    let isDone = range.next == range.end
    wanted[ask.range] = isDone ? nil : range
    return [.handOver(ask.range, data)] + (isDone ? [.finish(ask.range)] : [])
  }

  private mutating func end(_ reason: VideoEnd) -> [Step] {
    phase = .ended
    return [.end(reason)] + refuseAll()
  }

  private mutating func refuseAll() -> [Step] {
    defer { wanted = [:] }
    forgetAsk()
    return wanted.keys.sorted().map(Step.refuse)
  }

  private mutating func forgetAsk() {
    asked = nil
    isPausing = false
  }

  /// One piece at a time. The ranges take turns, and a new one goes first: the player wants it after a jump.
  private mutating func nextAsk() -> Ask? {
    guard phase == .playing, link != nil, asked == nil, !isPausing,
      let (id, range) = wanted.min(by: { ($0.value.lastServed, -$0.key) < ($1.value.lastServed, -$1.key) })
    else { return nil }
    asksSent += 1
    let end = min(range.end, range.next + pace.pieceSize)
    let ask = Ask(number: asksSent, range: id, bytes: range.next..<end)
    asked = ask
    return ask
  }
}

/// Why a video stopped although nobody closed it.
enum VideoEnd: Equatable, Sendable {
  case mac(RemoteFileError)
  case gate(MacFilesProblem)
  case noAnswer

  init(_ error: any Error) {
    switch error {
    case let error as RemoteFileError: self = .mac(error)
    case let error as MacFilesProblem: self = .gate(error)
    default: self = .noAnswer
    }
  }

  var error: any Error {
    switch self {
    case .mac(let error): error
    case .gate(let error): error
    case .noAnswer: KageSSHError.noAnswer
    }
  }
}

/// How much is asked for at once: what arrives in about a second, so that a jump doesn't wait for a piece nobody wants
/// any more.
struct VideoPace: Hashable, Sendable {
  static let smallest: Int64 = 64 << 10
  static let largest = DeviceVideoPiece.largest

  private(set) var pieceSize: Int64 = 256 << 10

  mutating func learn(bytes: Int, of asked: Int, took: Duration) {
    if took > .milliseconds(1500) { pieceSize = max(Self.smallest, pieceSize / 2) }
    if took < .milliseconds(500), Int64(bytes) == pieceSize { pieceSize = min(Self.largest, pieceSize * 2) }
  }
}
