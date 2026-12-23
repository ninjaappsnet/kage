import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct WatchBench {
  struct Shown {
    var kind: DeviceWatchFrame
    var payload: Data
    var instant: ContinuousClock.Instant
  }

  static let shell: pid_t = 4711
  static let showNow = "\u{1B}[?2026l"
  static let plainRequest = ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data([0, 0, 0, 0, 0, 0, 0, 0]))
  static let historyRequest = ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data([1, 0xD0, 0x07, 0, 0, 0, 0, 0]))
  static let visibleRequest = ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data([1, 0, 0, 0, 0, 0, 0, 0]))
  static let wholeRequest = ZmxMessage(tag: ZmxMessage.Tag.history, payload: Data([1]))
  static let infoRequest = ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data())
  static let captures = [plainRequest, historyRequest, visibleRequest]

  var follower = DeviceScreenFollower()
  var now = ContinuousClock.now
  var size: DeviceTerminalSize? = DeviceTerminalSize(rows: 5, columns: 20)
  var asked: [ZmxMessage] = []
  var shown: [Shown] = []

  var screens: [DeviceWatchScreen] {
    shown.filter { $0.kind == .screen }.compactMap { DeviceWatchScreen(payload: $0.payload) }
  }
  var contents: [String] { screens.map { String(bytes: $0.content, encoding: .utf8) ?? "" } }
  var outputs: [String] { shown.filter { $0.kind == .output }.map { String(bytes: $0.payload, encoding: .utf8) ?? "" } }
  var requests: Int { asked.count { $0 == Self.visibleRequest || $0 == Self.wholeRequest } }

  mutating func start() { apply(follower.start()) }

  mutating func receive(_ tag: UInt8, _ payload: Data) {
    let size = size
    apply(
      follower.receive(ZmxMessage(tag: tag, payload: payload), at: now) { $0 == Self.shell ? size : nil })
  }

  mutating func output(_ text: String) { receive(ZmxMessage.Tag.output, Data(text.utf8)) }

  mutating func capture(_ text: String) { receive(ZmxMessage.Tag.capture, Data(text.utf8)) }

  mutating func info(_ payload: Data = Self.infoPayload) { receive(ZmxMessage.Tag.info, payload) }

  mutating func wait(_ duration: Duration) {
    now = now.advanced(by: duration)
    let size = size
    apply(follower.tick(at: now) { $0 == Self.shell ? size : nil })
  }

  mutating func end() { apply(follower.end()) }

  mutating func waitForStandstill() { wait(DeviceScreenFollower.standstill) }

  mutating func answer(_ visible: String = "SCREEN") {
    capture("SCREEN")
    capture(visible)
    capture(visible)
  }

  mutating func join(_ visible: String = "SCREEN") {
    start()
    info()
    answer(visible)
    info()
  }

  mutating func becomeCertain() {
    output("\u{1B}[m")
    waitForStandstill()
    answer()
  }

  static let infoPayload =
    Data(count: 8) + withUnsafeBytes(of: shell.littleEndian) { Data($0) } + Data(count: 540)

  private mutating func apply(_ steps: [DeviceScreenFollower.Step]) {
    for step in steps {
      switch step {
      case .ask(let message):
        #expect([ZmxMessage.Tag.info, ZmxMessage.Tag.capture, ZmxMessage.Tag.history].contains(message.tag))
        asked.append(message)
      case .show(let kind, let payload): shown.append(Shown(kind: kind, payload: payload, instant: now))
      }
    }
  }
}

nonisolated struct DeviceSessionWatchTests {
  private func joined() -> WatchBench {
    var bench = WatchBench()
    bench.join()
    return bench
  }

  private func certain() -> WatchBench {
    var bench = joined()
    bench.becomeCertain()
    return bench
  }

  @Test
  func itAsksForThePlainTextThenTheHistoryThenTheVisibleScreen() {
    var bench = WatchBench()
    bench.start()
    #expect(bench.asked == [WatchBench.infoRequest])
    bench.info()
    #expect(bench.asked == [WatchBench.infoRequest] + WatchBench.captures + [WatchBench.infoRequest])
    #expect(bench.follower.deadline == nil)
  }

  @Test
  func oneScreenWithItsSizeArrivesWithTheLastPart() {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.capture("one\ntwo")
    bench.capture("h1\r\nh2\r\nh3\r\n\u{1B}[1mone\r\ntwo")
    #expect(bench.shown.isEmpty)
    bench.capture("\u{1B}[1mone\r\ntwo")
    #expect(bench.shown.map(\.kind) == [.screen])
    #expect(bench.screens.map(\.rows) == [5] && bench.screens.map(\.columns) == [20])
    #expect(
      bench.contents == [
        "h1\r\nh2\r\nh3\r\n\u{1B}[1mone\r\ntwo"
          + "\u{1B}[0m\u{1B}[?2026l\u{1B}[?6l\u{1B}[?69l\u{1B}[r\u{1B}[5;1H\r\n\r\n\r\n\u{1B}[H\u{1B}[J"
          + "\u{1B}[1mone\r\ntwo" + WatchBench.showNow
      ])
    #expect(bench.follower.deadline == bench.now.advanced(by: .seconds(1)))
  }

  struct HistoryCase: Sendable {
    var visible: String
    var history: String
    var pushedLines: Int?
  }

  @Test(arguments: [
    HistoryCase(visible: "a\r\nb", history: "h\r\na\r\nb", pushedLines: 1),
    HistoryCase(visible: "", history: "h1\r\nh2\r\nh3\r\nh4\r\nh5\r\nh6", pushedLines: 5),
    HistoryCase(visible: "", history: "h1", pushedLines: 1),
    HistoryCase(visible: "a\r\nb\r\nc\r\nd\r\ne", history: "h\r\na\r\nb\r\nc\r\nd\r\ne", pushedLines: 0),
    HistoryCase(visible: "a\r\nb\r\nc\r\nd\r\ne\r\nf", history: "h\r\na\r\nb\r\nc\r\nd\r\ne\r\nf", pushedLines: 0),
    HistoryCase(visible: "a", history: "a"), HistoryCase(visible: "a\r\nb", history: "a\r\nb"),
    HistoryCase(visible: "", history: ""),
  ])
  func theHistoryIsPushedUpExactlyAboveTheVisibleScreen(_ example: HistoryCase) {
    let parts = DeviceScreenParts(
      plain: Data(example.visible.replacing("\r\n", with: "\n").utf8), history: Data(example.history.utf8),
      visible: Data(example.visible.utf8))
    let expected = example.pushedLines.map {
      example.history + "\u{1B}[0m\u{1B}[?2026l\u{1B}[?6l\u{1B}[?69l\u{1B}[r\u{1B}[5;1H"
        + String(repeating: "\r\n", count: $0) + "\u{1B}[H\u{1B}[J" + example.visible
    }
    #expect(String(bytes: parts.joined(rows: 5), encoding: .utf8) == expected ?? example.visible)
    #expect(String(bytes: parts.joined(rows: 0), encoding: .utf8) == example.visible)
  }

  private func framesFit(_ bench: WatchBench) -> Bool {
    bench.shown.allSatisfy { shown in
      var bytes = shown.kind.encoded(shown.payload)
      let frame = try? DeviceWatchFrame.next(&bytes)
      return frame?.0 == shown.kind && frame?.1 == shown.payload
    }
  }

  @Test(arguments: [5, 65_535], [-1, 0, 1])
  func aHistoryAtTheLimitAlwaysGivesAFrameThePhoneAccepts(_ rows: Int, _ excess: Int) {
    let lines = Data(String(repeating: "\r\n", count: 65_535).utf8)
    let visible = Data("v".utf8)
    let filler = DeviceScreenParts.largestContent - lines.count - visible.count + excess
    let history = lines + Data(repeating: 0x61, count: filler)
    var bench = WatchBench()
    bench.size = DeviceTerminalSize(rows: rows, columns: 20)
    bench.start()
    bench.info()
    bench.output("\u{1B}]0;" + String(repeating: "t", count: DeviceEscapeTracker.longestReplay))
    for part in [visible, history, visible] { bench.receive(ZmxMessage.Tag.capture, part) }
    #expect(framesFit(bench))
    #expect(bench.screens.map { $0.content.count > history.count } == [excess < 0])
  }

  @Test(arguments: [-1, 0, 1])
  func aWholeHistoryAtTheLimitAlwaysGivesAFrameThePhoneAccepts(_ excess: Int) {
    let history = Data("first\r\n".utf8) + Data(repeating: 0x61, count: DeviceScreenParts.largestContent - 7 + excess)
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.info()
    bench.output("\u{1B}]0;" + String(repeating: "t", count: DeviceEscapeTracker.longestReplay))
    bench.receive(ZmxMessage.Tag.history, history)
    #expect(framesFit(bench))
    #expect(bench.screens.map { $0.content.starts(with: Data("first".utf8)) } == [excess <= 0])
  }

  @Test
  func aHistoryTooLargeForAFrameIsLeftOut() {
    let history = Data("h\r\n".utf8) + Data(repeating: 0x61, count: DeviceWatchFrame.largestPayload)
    let parts = DeviceScreenParts(plain: Data("a".utf8), history: history, visible: Data("a".utf8))
    #expect(parts.joined(rows: 5) == Data("a".utf8))
  }

  @Test
  func outputBeforeTheFirstScreenIsOnItAndItsUnfinishedEndIsReplayed() {
    var bench = WatchBench()
    bench.start()
    bench.output("a")
    bench.info()
    bench.output("b\u{1B}[3")
    bench.answer()
    #expect(bench.contents.map { $0.hasSuffix(WatchBench.showNow + "\u{1B}[3") } == [true])
    bench.output("1mred")
    #expect(bench.outputs == ["1mred"])
    #expect(bench.requests == 1)
  }

  @Test(arguments: [0, 1, 2])
  func outputAmongThePartsLeavesOnlyTheVisibleScreenAndAsksNothing(_ partsBefore: Int) {
    var bench = WatchBench()
    bench.start()
    bench.info()
    for (index, part) in ["v", "h1\r\nh2\r\nv", "v"].enumerated() {
      if index == partsBefore { bench.output("\u{1B}[m") }
      bench.capture(part)
    }
    bench.info()
    #expect(bench.screens.count == 1)
    #expect(bench.contents.first?.hasPrefix("h1") == (partsBefore == 0))
    #expect(partsBefore == 0 || bench.contents == ["v" + WatchBench.showNow])
    #expect(bench.requests == 1 && bench.outputs.isEmpty)
    bench.output("next")
    #expect(bench.outputs == ["next"] && bench.requests == 1)
  }

  @Test
  func aTornHistoryIsWholeAgainOnTheNextScreen() {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.capture("v")
    bench.output("\u{1B}[m")
    bench.capture("h\r\nv")
    bench.capture("v")
    bench.output("\u{1B}[?1049l")
    bench.waitForStandstill()
    bench.capture("v")
    bench.capture("h\r\nv")
    bench.capture("v")
    #expect(bench.contents.map { $0.hasPrefix("h") } == [false, true])
  }

  @Test
  func aZmxWithoutCapturesShowsItsHistory() {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.info()
    #expect(bench.asked.last == WatchBench.wholeRequest && bench.shown.isEmpty)
    bench.output("a\u{1B}[3")
    bench.receive(ZmxMessage.Tag.history, Data("h\r\nv".utf8))
    #expect(bench.contents == ["h\r\nv" + WatchBench.showNow + "\u{1B}[3"])
    #expect(bench.screens.map(\.rows) == [5])
    bench.output("\u{1B}[?1049l")
    bench.waitForStandstill()
    bench.receive(ZmxMessage.Tag.history, Data("again".utf8))
    #expect(bench.contents.last == "again" + WatchBench.showNow)
    #expect(bench.asked.suffix(2) == [WatchBench.wholeRequest, WatchBench.wholeRequest])
    #expect(bench.asked.count == 7)
  }

  private func shownWithoutCaptures(_ history: Data) -> DeviceWatchScreen? {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.info()
    bench.receive(ZmxMessage.Tag.history, history)
    #expect(bench.shown.allSatisfy { $0.payload.count <= DeviceWatchFrame.largestPayload })
    return bench.screens.last
  }

  @Test(arguments: [(1, 1), (1_999, 1), (2_000, 1), (2_001, 2), (5_000, 3_001)])
  func aZmxWithoutCapturesShowsAtMostTheLast2000Lines(lines: Int, first: Int) {
    func text(_ range: ClosedRange<Int>) -> String { range.map { "line \($0)" }.joined(separator: "\r\n") }
    let shown = shownWithoutCaptures(Data(text(1...lines).utf8))
    #expect(shown?.content == Data((text(first...lines) + WatchBench.showNow).utf8))
  }

  struct LargeHistory: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var lines: [Int]
    var keptLines: Int
  }

  @Test(arguments: [
    LargeHistory(testDescription: "one line", lines: [DeviceWatchFrame.largestPayload + 1], keptLines: 0),
    LargeHistory(testDescription: "first line", lines: [DeviceWatchFrame.largestPayload + 1, 5, 6], keptLines: 2),
    LargeHistory(testDescription: "line in the middle", lines: [5, DeviceWatchFrame.largestPayload, 6], keptLines: 1),
    LargeHistory(testDescription: "lines that fit only alone", lines: [9 << 20, 8 << 20, 7 << 20], keptLines: 2),
  ])
  func aZmxWithoutCapturesNeverSendsMoreThanAFrameHolds(_ example: LargeHistory) {
    func text(_ lines: some Sequence<Int>) -> Data {
      var text = Data()
      for length in lines { text += (text.isEmpty ? "" : "\r\n").utf8 + Data(repeating: 0x61, count: length) }
      return text
    }
    let shown = shownWithoutCaptures(text(example.lines))
    let isExpected = shown?.content == text(example.lines.suffix(example.keptLines)) + Data(WatchBench.showNow.utf8)
    #expect(isExpected, "shown \(shown?.content.count ?? -1) bytes")
  }

  @Test
  func theInfoAfterTheCapturesChangesNothingHoweverLateItComes() {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.capture("v")
    bench.capture("v")
    bench.size = DeviceTerminalSize(rows: 6, columns: 20)
    bench.capture("v")
    bench.waitForStandstill()
    let asked = bench.asked
    #expect(asked.suffix(3) == WatchBench.captures)
    bench.info()
    #expect(bench.asked == asked)
    bench.answer()
    #expect(bench.screens.map(\.rows) == [6])
  }

  @Test
  func aBusySessionIsFollowedWithoutAnotherScreen() {
    var bench = certain()
    let (requests, shown) = (bench.requests, bench.outputs.count)
    let texts = (0..<2_000).map { "\u{1B}[3\($0 % 8)m\u{4F5C} \($0)\u{7}\r\n\u{1B}[?1049h\u{1B}[?2026h" }
    for text in texts {
      bench.output(text)
      bench.wait(.milliseconds(3))
    }
    #expect(bench.requests == requests)
    #expect(Array(bench.outputs.dropFirst(shown)) == texts)
  }

  @Test
  func growingSurerAsksAtMostThreeTimesAndTheOutputThatShowsItIsNotPassedOn() {
    var bench = joined()
    for text in [";5", "Hcd", "\u{1B}[m", "8", "x\u{7}", "\u{1B}[1m", "\u{18}"] {
      bench.output(text)
      if bench.follower.deadline == bench.now.advanced(by: DeviceScreenFollower.standstill) {
        bench.waitForStandstill()
        bench.answer()
      }
    }
    #expect(bench.requests == 4)
    #expect(bench.outputs == ["8", "x\u{7}", "\u{1B}[1m", "\u{18}"])
  }

  @Test
  func everyProgramThatLeavesTheAlternateScreenGetsAFreshOne() {
    var bench = certain()
    for round in 1...3 {
      bench.output("\u{1B}[?1049hfull")
      bench.output("\u{1B}[?10")
      bench.output("49l$ ")
      #expect(bench.requests == 1 + round)
      bench.waitForStandstill()
      bench.answer()
      #expect(bench.requests == 2 + round)
    }
    #expect(bench.outputs == Array(repeating: ["\u{1B}[?1049hfull", "\u{1B}[?10"], count: 3).flatMap(\.self))
  }

  @Test(arguments: [false, true])
  func aNewSizeGetsAFreshScreenAfterStandingStill(_ isNoticedByOutput: Bool) {
    var bench = certain()
    bench.size = DeviceTerminalSize(rows: 9, columns: 30)
    if isNoticedByOutput {
      bench.output("wrapped anew")
    } else {
      bench.wait(.milliseconds(999))
      #expect(bench.follower.deadline == bench.now.advanced(by: .milliseconds(1)))
      bench.wait(.milliseconds(1))
    }
    #expect(bench.follower.deadline == bench.now.advanced(by: .milliseconds(250)))
    bench.wait(.milliseconds(249))
    bench.output("dropped\u{1B}[4")
    #expect(bench.requests == 2 && bench.outputs.isEmpty)
    bench.wait(.milliseconds(1))
    #expect(bench.requests == 3 && bench.screens.count == 2)
    #expect(bench.asked.suffix(3) == WatchBench.captures)
    bench.answer()
    #expect(bench.screens.last?.rows == 9 && bench.screens.last?.columns == 30)
    #expect(bench.contents.last?.hasSuffix(WatchBench.showNow + "\u{1B}[4") == true)
  }

  @Test
  func theSizeIsReadOnceASecondWhileNothingArrives() {
    var bench = certain()
    for _ in 0..<5 {
      bench.wait(.seconds(1))
      #expect(bench.follower.deadline == bench.now.advanced(by: .seconds(1)))
    }
    #expect(bench.requests == 2 && bench.screens.count == 2)
  }

  @Test
  func aSizeThatChangesWhileAskingIsNeverShownWithTheOldScreen() {
    var bench = WatchBench()
    bench.start()
    bench.info()
    bench.capture("v")
    bench.size = DeviceTerminalSize(rows: 9, columns: 30)
    bench.capture("h\r\nv")
    bench.capture("v")
    #expect(bench.shown.isEmpty)
    bench.size = DeviceTerminalSize(rows: 12, columns: 30)
    bench.waitForStandstill()
    #expect(bench.requests == 1)
    bench.waitForStandstill()
    #expect(bench.requests == 2)
    bench.answer()
    #expect(bench.screens.map(\.rows) == [12])
  }

  @Test
  func draggingAWindowSendsOneScreenAtItsEnd() {
    var bench = certain()
    for step in 1...40 {
      bench.size = DeviceTerminalSize(rows: 5 + step, columns: 20 + step)
      bench.output("step \(step)")
      bench.wait(.milliseconds(20))
    }
    #expect(bench.requests == 2)
    bench.wait(.milliseconds(250))
    bench.wait(.milliseconds(250))
    bench.answer()
    #expect(bench.screens.count == 3 && bench.screens.last?.rows == 45)
  }

  @Test
  func noDragSendsMoreThanFourScreensASecond() {
    var random = DeviceWatchRandom(state: 11)
    var most = 0
    for _ in 0..<60 {
      var bench = certain()
      var asked = bench.asked.count
      for step in 0..<400 {
        if Int.random(in: 0..<12, using: &random) == 0 {
          bench.size = DeviceTerminalSize(rows: 5 + step, columns: 20)
        }
        if Bool.random(using: &random) { bench.output("\u{1B}[?1049l") }
        bench.wait(.milliseconds(Int.random(in: 1...60, using: &random)))
        if bench.asked.count > asked { bench.answer() }
        asked = bench.asked.count
      }
      let times = bench.shown.filter { $0.kind == .screen }.map(\.instant)
      for start in times {
        most = max(most, times.count { $0 >= start && $0 < start.advanced(by: .seconds(1)) })
      }
    }
    #expect(most == 4)
  }

  @Test
  func anUnknownSizeShowsTheVisibleScreenUntilItIsKnown() {
    var bench = WatchBench()
    bench.size = nil
    bench.start()
    bench.info()
    bench.capture("v")
    bench.capture("h\r\nv")
    bench.capture("v")
    #expect(bench.screens == [DeviceWatchScreen(rows: 0, columns: 0, content: Data(("v" + WatchBench.showNow).utf8))])
    bench.size = DeviceTerminalSize(rows: 5, columns: 20)
    bench.wait(.seconds(1))
    bench.size = nil
    bench.waitForStandstill()
    bench.answer()
    #expect(bench.screens.map(\.rows) == [0, 5])
    bench.wait(.seconds(1))
    bench.output("\r\n")
    #expect(bench.outputs == ["\r\n"])
  }

  @Test
  func anInfoWithoutAProcessStillShowsTheScreen() {
    var bench = WatchBench()
    bench.start()
    bench.info(Data(count: 4))
    bench.answer()
    #expect(bench.screens.map(\.rows) == [0])
  }

  struct Join: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var bytes: [UInt8]
    var unfinished: [[UInt8]]
    var cuts: [Int]
  }

  static let joins: [Join] = DeviceEscapeTrackerTests.cases.flatMap { example in
    example.pieces.indices.map { last in
      let ends = example.pieces[...last].map(\.ends)
      let all = ends.flatMap(\.self)
      let start = all.count - ends[last].count
      return Join(
        testDescription: "\(example.testDescription), piece \(last)", bytes: all.map(\.byte),
        unfinished: [[]] + all.map(\.unfinished), cuts: Array(start..<all.count))
    }
  }

  @Test(arguments: joins)
  func whereverAViewerJoinsAQuietSessionItEndsWithItsScreen(_ join: Join) {
    for cut in join.cuts {
      for size in [1, 2, join.bytes.count] {
        var bench = WatchBench()
        bench.join("at \(cut)")
        var sent = cut
        while sent < join.bytes.count {
          let next = min(sent + size, join.bytes.count)
          bench.receive(ZmxMessage.Tag.output, Data(join.bytes[sent..<next]))
          sent = next
        }
        if bench.follower.deadline == bench.now.advanced(by: DeviceScreenFollower.standstill) {
          bench.waitForStandstill()
          bench.answer("at \(sent)")
        }
        guard join.unfinished[sent].isEmpty else { continue }
        let passed = bench.shown.drop { $0.kind != .screen }.reversed().prefix { $0.kind == .output }
        let taken = join.bytes.count - passed.reduce(0) { $0 + $1.payload.count }
        let expected = Data(("at \(taken)" + WatchBench.showNow).utf8) + Data(join.unfinished[taken])
        #expect(bench.screens.last?.content.suffix(expected.count) == expected, "joined at \(cut), pieces of \(size)")
        #expect(bench.requests <= 2)
      }
    }
  }

  struct AwkwardJoin: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var pieces: [[UInt8]]

    init(_ name: String, _ pieces: String...) {
      self.init(name, pieces.map { Array($0.utf8) })
    }

    init(_ name: String, _ pieces: [[UInt8]]) {
      testDescription = name
      self.pieces = pieces
    }
  }

  static let awkwardJoins = [
    AwkwardJoin("inside a colour", "1mred"),
    AwkwardJoin("inside a character", [[0x9C, 0x63, 0x64]]),
    AwkwardJoin("inside a character, rest in pieces", [[0x9F], [0x98], [0x80], [0x63, 0x64]]),
    AwkwardJoin("inside a character at the end of the output", [[0x98, 0x80]]),
    AwkwardJoin("inside a title", "tle\u{7}cd"),
    AwkwardJoin("inside a title, rest in pieces", "t", "le", "\u{7}", "cd"),
    AwkwardJoin("inside a device string", "4e", "\u{1B}", "\\", "cd"),
    AwkwardJoin("inside a device string holding a bell", "\u{7}", "4e", "\u{1B}", "\\", "cd"),
    AwkwardJoin("inside a cursor move", "5Hcd"),
    AwkwardJoin("inside a cursor move holding a bell", "\u{7}", ";5", "Hcd", "\u{1B}[1mef"),
    AwkwardJoin("inside a link", "/b\u{7}", "link\u{1B}]8;;\u{7}cd"),
    AwkwardJoin("between saving and restoring the cursor", "\u{1B}8xxxxx"),
    AwkwardJoin("inside the last escape of the output", "8"),
    AwkwardJoin("in an open synchronized frame", "\u{1B}[4;1Hmore\u{1B}[?2026l"),
    AwkwardJoin("in reverse video before a gap", "\u{1B}[0mc"),
    AwkwardJoin("in insert mode", "\u{1B}[1;3Hxy"),
    AwkwardJoin("at the edge of a line", "yz"),
    AwkwardJoin("in line drawing", "qk"),
    AwkwardJoin("with the cursor outside the scrolling region", "\r\n\r\nnext"),
    AwkwardJoin("on the alternate screen", "\u{1B}[?1049l\r\nback"),
  ]

  @Test(arguments: awkwardJoins)
  func anAwkwardJoinEndsWithOneFreshScreen(_ join: AwkwardJoin) {
    var bench = WatchBench()
    bench.join("early")
    for piece in join.pieces { bench.receive(ZmxMessage.Tag.output, Data(piece)) }
    bench.waitForStandstill()
    bench.answer("late")
    #expect(bench.contents == ["early" + WatchBench.showNow, "late" + WatchBench.showNow])
    #expect(bench.requests == 2 && bench.shown.last?.kind == .screen)
  }

  @Test(arguments: awkwardJoins)
  func anAwkwardJoinThatUnfoldsSlowlyLosesNothingAfterItsLastScreen(_ join: AwkwardJoin) {
    var bench = WatchBench()
    bench.join()
    var afterTheScreen: [Data] = []
    for piece in join.pieces {
      bench.receive(ZmxMessage.Tag.output, Data(piece))
      afterTheScreen.append(Data(piece))
      guard bench.follower.deadline == bench.now.advanced(by: DeviceScreenFollower.standstill) else { continue }
      bench.waitForStandstill()
      bench.answer()
      afterTheScreen = []
    }
    #expect(bench.shown.suffix(afterTheScreen.count).map(\.payload) == afterTheScreen)
    #expect(bench.shown.dropLast(afterTheScreen.count).last?.kind == .screen)
    #expect((2...4).contains(bench.requests))
  }

  @Test
  func outputDroppedForAScreenThatNeverComesIsPassedOnAtTheEnd() {
    var bench = joined()
    bench.output("LAST")
    bench.output("-WORDS\r\n")
    bench.waitForStandstill()
    bench.output("logout\r\n")
    bench.capture("v")
    bench.output("bye")
    #expect(bench.outputs.isEmpty)
    bench.end()
    #expect(bench.outputs == ["LAST-WORDS\r\nlogout\r\nbye"])
    #expect(bench.shown.map(\.kind) == [.screen, .output, .ended])
  }

  @Test
  func aSessionThatEndsBeforeItsFirstScreenOnlyEnds() {
    var bench = WatchBench()
    bench.start()
    bench.output("a")
    bench.info()
    bench.output("b")
    bench.end()
    #expect(bench.shown.map(\.kind) == [.ended])
  }

  @Test
  func aSessionThatEndsWithNothingDroppedOnlyEnds() {
    var bench = certain()
    bench.output("passed on")
    bench.end()
    #expect(bench.shown.map(\.kind) == [.screen, .screen, .output, .ended])
  }

  @Test
  func outputIsKeptWhenTheSizeChangesUnderTheLastPartAndForgottenOnceAScreenHasIt() {
    var bench = certain()
    bench.output("\u{1B}[?1049lfirst ")
    bench.waitForStandstill()
    bench.size = DeviceTerminalSize(rows: 9, columns: 30)
    bench.answer()
    bench.output("second")
    var ended = bench
    ended.end()
    #expect(ended.outputs == ["\u{1B}[?1049lfirst second"])
    #expect(ended.screens.count == 2 && ended.shown.last?.kind == .ended)
    bench.waitForStandstill()
    bench.answer()
    bench.end()
    #expect(bench.outputs.isEmpty && bench.screens.count == 3 && bench.shown.last?.kind == .ended)
  }

  @Test(arguments: [18, 40])
  func aFloodBeforeTheEndKeepsItsNewestLinesThatFitAFrame(_ lines: Int) {
    var bench = certain()
    bench.output("\u{1B}[?1049l")
    let line = Data(repeating: 0x61, count: (1 << 20) - 3)
    var most = 0
    for number in 0..<lines {
      bench.receive(ZmxMessage.Tag.output, Data([UInt8(0x41 + number)]) + line + Data("\r\n".utf8))
      most = max(most, bench.follower.dropped.count)
    }
    bench.output("last words")
    bench.end()
    let words = bench.shown.dropLast().last?.payload ?? Data()
    #expect(framesFit(bench) && bench.shown.last?.kind == .ended)
    #expect(
      words.count == 15 << 20 + 10 && words.first == UInt8(0x41 + lines - 15)
        && words.suffix(10) == Data("last words".utf8))
    #expect(most > 1 << 20 && most <= 21 << 20)
  }

  @Test(.offTheMainThread, .serialized, arguments: DeviceWatchExplorer.scripts.indices)
  func howeverOutputResizesAndAnswersInterleaveTheRulesHold(_ index: Int) {
    var explorer = DeviceWatchExplorer(script: DeviceWatchExplorer.scripts[index])
    explorer.explore()
    #expect(explorer.failure == nil)
    #expect(explorer.visited > 1_000 && explorer.screens > 100, "\(explorer.visited) states")
    #expect(explorer.mostRequests > explorer.script.sizes)
    #expect(explorer.lastWords > 100, "\(explorer.lastWords) ends with dropped output, \(explorer.visited) states")
  }
}
