import Foundation
import Testing

@testable import KageMobileKit

/// Every order of what can happen to a video, over the app's own ``VideoFeed``. What formal/ios-named-video/ shows of
/// the design, this shows of the code.
extension NamedVideoTests {
  fileprivate struct World: Hashable {
    struct Wanted: Hashable {
      var next: Int64
      var end: Int64
    }

    static let file: Range<Int64> = 0..<4

    var feed = VideoFeed(size: 4, version: "0")
    var wanted: [Int: Wanted] = [:]
    var underway: [VideoFeed.Ask] = []
    var awaited: Int?
    var macsVersion = 0
    var ranges = 0
    var links = 0
    var isConnected = false
    var isPausing = false
    var losses = 0
    var ended = false
    var closed = false

    static func byte(_ place: Int64, of version: Int) -> UInt8 { UInt8(version * 16) + UInt8(place) }
  }

  fileprivate enum Event: Hashable, CaseIterable {
    case wantAll, wantEnd, giveUpFirst, giveUpLast, connect, disconnect, pauseOver, change, close
    case answerFirst, answerLast, answerFirstShort, answerLastShort, loseFirst, loseLast
  }

  fileprivate struct Broken: Error, CustomStringConvertible {
    var description: String
  }

  @Test
  func inEveryOrderThePlayerGetsOnlyTheBytesItAskedForInTheirPlaceAndOfOneVersion() throws {
    var seen: Set<World> = [World()]
    var path: [(world: World, events: ArraySlice<Event>)] = [(World(), [])]
    var (handedOver, ended, steps) = (0, 0, 0)
    while let (world, events) = path.popLast() {
      for event in Event.allCases {
        var next = world
        guard let taken = next.after(event) else { continue }
        steps += 1
        do {
          for step in taken { try next.check(step) }
          try next.check()
          try next.lateAnswersChangeNothing()
        } catch {
          throw Broken(description: "\(error) after \(events.map { "\($0)" } + ["\(event)"])")
        }
        handedOver += taken.count { if case .handOver = $0 { true } else { false } }
        ended += next.ended ? 1 : 0
        if seen.insert(next).inserted { path.append((next, events + [event])) }
      }
    }
    print("WALKED \(seen.count) worlds, \(steps) steps, \(handedOver) pieces, \(ended) ends")
    #expect(seen.count > 1_000 && handedOver > 100 && ended > 100)
  }
}

extension NamedVideoTests.World {
  /// Nil when it can't happen here.
  fileprivate mutating func after(_ event: NamedVideoTests.Event) -> [VideoFeed.Step]? {
    switch event {
    case .wantAll, .wantEnd:
      guard ranges < 2, !closed else { return nil }
      ranges += 1
      let bytes: Range<Int64> = event == .wantAll ? Self.file : 2..<9
      wanted[ranges] = Wanted(next: bytes.lowerBound, end: min(4, bytes.upperBound))
      return feed.take(.wanted(ranges, bytes))
    case .giveUpFirst, .giveUpLast:
      guard let id = event == .giveUpFirst ? wanted.keys.min() : wanted.keys.max() else { return nil }
      wanted[id] = nil
      return feed.take(.givenUp(id))
    case .connect:
      guard links < 2 else { return nil }
      links += 1
      (isConnected, awaited, isPausing) = (true, nil, false)
      return feed.take(.connected(links))
    case .disconnect:
      guard isConnected else { return nil }
      (isConnected, awaited, isPausing) = (false, nil, false)
      return feed.take(.disconnected(links))
    case .pauseOver:
      guard isPausing else { return nil }
      isPausing = false
      return feed.take(.pauseOver)
    case .change:
      guard macsVersion == 0 else { return nil }
      macsVersion = 1
      return []
    case .close:
      guard !closed else { return nil }
      closed = true
      return feed.take(.closed)
    case .answerFirst, .answerLast, .answerFirstShort, .answerLastShort, .loseFirst, .loseLast:
      return answered(event)
    }
  }

  private mutating func answered(_ event: NamedVideoTests.Event) -> [VideoFeed.Step]? {
    let isFirst = [.answerFirst, .answerFirstShort, .loseFirst].contains(event)
    guard let ask = isFirst ? underway.first : underway.last, isFirst || underway.count > 1 else { return nil }
    if [.loseFirst, .loseLast].contains(event) {
      guard losses < 4 else { return nil }
      losses += 1
    }
    underway.removeAll { $0.number == ask.number }
    if ask.number == awaited { awaited = nil }
    if [.loseFirst, .loseLast].contains(event) {
      return feed.take(.failed(number: ask.number, KageSSHError.closed))
    }
    let isShort = [.answerFirstShort, .answerLastShort].contains(event)
    let bytes = isShort ? ask.bytes.prefix(1) : ask.bytes
    return feed.take(.arrived(number: ask.number, piece(bytes), took: .seconds(1)))
  }

  private func piece(_ bytes: Range<Int64>) -> DeviceVideoPiece {
    DeviceVideoPiece(
      data: Data(bytes.map { Self.byte($0, of: macsVersion) }), offset: bytes.lowerBound, size: 4,
      version: "\(macsVersion)")
  }

  fileprivate mutating func check(_ step: VideoFeed.Step) throws {
    func promise(_ isKept: Bool, _ broken: String) throws {
      if !isKept { throw NamedVideoTests.Broken(description: broken) }
    }
    switch step {
    case .ask(let ask):
      let range = wanted[ask.range]
      try promise(!ended && !closed, "asks after the end")
      try promise(isConnected, "asks without a connection")
      try promise(awaited == nil, "asks for two pieces at once")
      try promise(!isPausing, "asks during the pause")
      try promise(ask.bytes.lowerBound == range?.next && !ask.bytes.isEmpty, "asks for another place")
      try promise(ask.bytes.upperBound <= range?.end ?? 0, "asks for more than is wanted")
      (awaited, underway) = (ask.number, underway + [ask])
    case .handOver(let id, let data):
      guard let range = wanted[id] else { throw NamedVideoTests.Broken(description: "bytes for a range given up") }
      let end = range.next + Int64(data.count)
      try promise(end <= range.end, "more bytes than wanted")
      try promise(Array(data) == (range.next..<end).map { Self.byte($0, of: 0) }, "wrong bytes")
      wanted[id]?.next = end
    case .finish(let id):
      guard let range = wanted.removeValue(forKey: id) else {
        throw NamedVideoTests.Broken(description: "finishes a range given up")
      }
      try promise(range.next == range.end, "finishes a range that isn't whole")
    case .refuse(let id):
      try promise(ended || closed, "refuses while it plays")
      try promise(wanted.removeValue(forKey: id) != nil, "refuses a range given up")
    case .pause: isPausing = true
    case .end(let reason):
      try promise(!ended && !closed, "ends twice")
      switch reason {
      case .mac(.fileChanged): try promise(macsVersion == 1, "says the file changed, which it did not")
      case .noAnswer: try promise(losses > VideoFeed.mostFailures, "gives up too early")
      default: try promise(false, "ends for \(reason)")
      }
      ended = true
    }
  }

  fileprivate func check() throws {
    let isOver = ended || closed
    if isOver, !wanted.isEmpty { throw NamedVideoTests.Broken(description: "a range waits after the end") }
    if !isOver, isConnected, !isPausing, !wanted.isEmpty, awaited == nil {
      throw NamedVideoTests.Broken(description: "a range is forgotten")
    }
    if feed.isOver != isOver { throw NamedVideoTests.Broken(description: "the end is \(isOver)") }
  }

  fileprivate func lateAnswersChangeNothing() throws {
    for ask in underway where ask.number != awaited {
      for event in [
        VideoFeed.Event.arrived(number: ask.number, piece(ask.bytes), took: .zero),
        .failed(number: ask.number, RemoteFileError.fileChanged),
      ] {
        var late = feed
        let steps = late.take(event)
        if !steps.isEmpty || late != feed { throw NamedVideoTests.Broken(description: "a late answer counts") }
      }
    }
  }
}
