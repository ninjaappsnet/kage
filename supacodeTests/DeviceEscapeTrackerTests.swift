import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceEscapeTrackerTests {
  enum Piece: Sendable {
    case text(String)
    case sequence(String)
    case openString(String)

    var ends: [(byte: UInt8, unfinished: [UInt8])] {
      switch self {
      case .text(let text):
        text.unicodeScalars.flatMap { Self.ends(of: Array(String($0).utf8), unfinished: []) }
      case .sequence(let sequence): Self.ends(of: Array(sequence.utf8), unfinished: [])
      case .openString(let sequence): Self.ends(of: Array(sequence.utf8), unfinished: Array(sequence.utf8))
      }
    }

    private static func ends(of bytes: [UInt8], unfinished: [UInt8]) -> [(byte: UInt8, unfinished: [UInt8])] {
      bytes.enumerated().map { index, byte in
        (byte, index == bytes.count - 1 ? unfinished : Array(bytes.prefix(index + 1)))
      }
    }
  }

  struct Case: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var pieces: [Piece]

    init(_ name: String, _ pieces: [Piece]) {
      testDescription = name
      self.pieces = pieces
    }
  }

  static let cases: [Case] = [
    Case(
      "colours",
      [
        .sequence("\u{1B}[31m"), .text("red "), .sequence("\u{1B}[38;5;123m"), .text("1"),
        .sequence("\u{1B}[48;2;10;20;30m"), .text("T"), .sequence("\u{1B}[38:2::10:20:30m"), .sequence("\u{1B}[4:3m"),
        .sequence("\u{1B}[0m"), .text("\r\n"),
      ]),
    Case(
      "cursor moves",
      [
        .sequence("\u{1B}[10;20H"), .text("here"), .sequence("\u{1B}[3A"), .sequence("\u{1B}7"), .text("far"),
        .sequence("\u{1B}8"), .sequence("\u{1B}[s"), .sequence("\u{1B}[u"), .sequence("\u{1B}M"),
        .sequence("\u{1B}D"), .text("xyz\u{8}\u{8}"), .sequence("\u{1B}[4X"), .sequence("\u{1B}[K"),
      ]),
    Case(
      "boxes",
      [
        .text("\u{256D}\u{2500}\u{2500}\u{256E}\r\n"), .sequence("\u{1B}(0"), .text("lqqk"), .sequence("\u{1B}(B"),
        .sequence("\u{1B})0"), .text("\u{E}lqk\u{F} plain"), .sequence("\u{1B}#8"),
      ]),
    Case(
      "synchronized frames",
      [
        .sequence("\u{1B}[?2026h"), .sequence("\u{1B}[2J"), .sequence("\u{1B}[H"), .text("frame"),
        .sequence("\u{1B}[?2026l"),
      ]),
    Case(
      "regions and margins",
      [
        .sequence("\u{1B}[5;15r"), .sequence("\u{1B}[2L"), .sequence("\u{1B}[?69h"), .sequence("\u{1B}[10;40s"),
        .sequence("\u{1B}[?6l"), .sequence("\u{1B}[r"),
      ]),
    Case(
      "alternate screen",
      [.sequence("\u{1B}[?1049h"), .text("full"), .sequence("\u{1B}[?1049l"), .text("shell again\r\n")]),
    Case("wide characters", [.text("\u{4F60}\u{597D}|\u{FF21}|\u{C548}\r\n")]),
    Case("emoji", [.text("\u{1F468}\u{200D}\u{1F469}|\u{1F44D}\u{1F3FD}|\u{26A0}\u{FE0F}|")]),
    Case("combining characters", [.text("e\u{301}|a\u{301}\u{323}|\u{915}\u{94D}\u{937}|")]),
    Case(
      "titles and links",
      [
        .sequence("\u{1B}]0;\u{2733} title\u{7}"), .openString("\u{1B}]8;;https://example.com/\u{4F5C}"),
        .sequence("\u{1B}\\"), .text("link"), .openString("\u{1B}]8;;"), .sequence("\u{1B}\\"),
      ]),
    Case(
      "device strings",
      [
        .openString("\u{1B}P$qm"), .sequence("\u{1B}\\"), .openString("\u{1B}P+q544e\u{7}4e\u{4F5C}"),
        .sequence("\u{1B}\\"), .openString("\u{1B}P1;2|17/ab"), .sequence("\u{1B}\\"), .openString("\u{1B}P1:2"),
        .sequence("\u{1B}\\"),
      ]),
    Case(
      "application strings",
      [
        .openString("\u{1B}_Ga=T;AAAA"), .sequence("\u{1B}\\"), .openString("\u{1B}^private"), .sequence("\u{1B}\\"),
        .openString("\u{1B}Xstart"), .sequence("\u{1B}\\"),
      ]),
    Case(
      "the older alternate screens",
      [
        .sequence("\u{1B}[?1047h"), .text("in"), .sequence("\u{1B}[?1047l"), .sequence("\u{1B}[?47h"), .text("alt"),
        .sequence("\u{1B}[?47l"), .text("end"),
      ]),
    Case(
      "tabs",
      [
        .text("a\tb\r\n"), .sequence("\u{1B}[3g"), .sequence("\u{1B}[5G"), .sequence("\u{1B}H"), .sequence("\u{1B}[1G"),
        .text("\tfive"), .sequence("\u{1B}[20G"), .sequence("\u{1B}[Z"), .text("back"),
      ]),
    Case(
      "wrapping",
      [.sequence("\u{1B}[?7l"), .text("no wrap"), .sequence("\u{1B}[?7h"), .text("wrap"), .sequence("\u{1B}[D")]),
    Case(
      "inserting and deleting",
      [
        .sequence("\u{1B}[4h"), .text("ins"), .sequence("\u{1B}[4l"), .sequence("\u{1B}[3@"), .sequence("\u{1B}[2P"),
        .sequence("\u{1B}[M"), .sequence("\u{1B}[8;1H"), .text("abc"), .sequence("\u{1B}[3b"), .sequence("\u{1B}[1K"),
        .sequence("\u{1B}[J"),
      ]),
    Case(
      "scrolling",
      [
        .sequence("\u{1B}[2S"), .sequence("\u{1B}[1T"), .sequence("\u{1B}[?6h"), .text("origin"),
        .sequence("\u{1B}[?6l"), .sequence("\u{1B}[3J"), .sequence("\u{1B}[E"), .sequence("\u{1B}[F"),
        .sequence("\u{1B}[3d"),
      ]),
    Case(
      "flags, keycaps and grapheme mode",
      [
        .sequence("\u{1B}[?2027h"),
        .text("\u{1F1F9}\u{1F1F7}|1\u{FE0F}\u{20E3}|\u{26A1}\u{FE0E}|\u{E01}\u{E33}|\u{627}\u{644}"),
      ]),
    Case(
      "questions to the terminal",
      [
        .sequence("\u{1B}[c"), .sequence("\u{1B}[6n"), .sequence("\u{1B}[5n"), .sequence("\u{1B}]10;?\u{7}"),
        .sequence("\u{1B}[?u"), .sequence("\u{1B}[18t"), .sequence("\u{1B}[14t"), .openString("\u{1B}]7;file:///tmp"),
        .sequence("\u{1B}\\"), .text("visible"),
      ]),
    Case(
      "queries and resets",
      [
        .sequence("\u{1B}[>c"), .sequence("\u{1B}[?2026$p"), .sequence("\u{1B}[!p"), .sequence("\u{1B}[>0q"),
        .sequence("\u{1B}[=1u"), .sequence("\u{1B}="), .sequence("\u{1B}>"), .sequence("\u{1B}c"), .text("after"),
      ]),
  ]

  private func settled() -> DeviceEscapeTracker {
    var tracker = DeviceEscapeTracker()
    tracker.consume(Data([0x18]))
    return tracker
  }

  @Test(arguments: cases)
  func everyCutLeavesTheUnfinishedSequenceOrCharacter(_ example: Case) {
    var tracker = settled()
    var sent: [UInt8] = []
    for end in example.pieces.flatMap(\.ends) {
      tracker.consume(Data([end.byte]))
      sent.append(end.byte)
      #expect(Array(tracker.unfinished) == end.unfinished, "after \(sent)")
      var atOnce = settled()
      atOnce.consume(Data(sent))
      #expect(atOnce.unfinished == tracker.unfinished && atOnce.certainty == tracker.certainty, "after \(sent)")
    }
    #expect(tracker.certainty == .certain)
  }

  @Test(
    arguments: [
      ([0xF0, 0x9F, 0x41], []), ([0xE4, 0xBD, 0xE4], [0xE4]), ([0xE0, 0x80], []), ([0xE0, 0xA0], [0xE0, 0xA0]),
      ([0xED, 0xA0], []), ([0xF0, 0x80], []), ([0xF4, 0x90], []), ([0xF4, 0x8F], [0xF4, 0x8F]), ([0xC1], []),
      ([0xFF], []), ([0x80], []), ([0xC2, 0x0A], []), ([0xC2, 0x1B], [0x1B]),
    ] as [([UInt8], [UInt8])])
  func aBrokenCharacterIsNotWaitedFor(_ bytes: [UInt8], _ unfinished: [UInt8]) {
    var tracker = settled()
    tracker.consume(Data(bytes))
    #expect(Array(tracker.unfinished) == unfinished)
  }

  @Test(
    arguments: [
      ([0x1B, 0x50, 0x24, 0x31, 0x9B, 0x33, 0x6D], 7), ([0x1B, 0x50, 0x31, 0x9B, 0x33, 0x6D], 0),
      ([0x1B, 0x50, 0x3E, 0x31, 0x9B, 0x33, 0x6D], 0), ([0x1B, 0x50, 0x31, 0x3E, 0x9B, 0x33, 0x6D], 7),
      ([0x1B, 0x50, 0x31, 0x3A, 0x9B, 0x33, 0x6D], 7), ([0x1B, 0x9B, 0x33], 3), ([0x1B, 0x5B, 0x9D, 0x07], 0),
      ([0x1B, 0x28, 0x90, 0x71, 0x9B, 0x6D], 6), ([0x1B, 0x5F, 0x41, 0x9B, 0x6D], 0), ([0x1B, 0x5B, 0x98, 0x6D], 4),
      ([0x1B, 0x5B, 0x33, 0x85], 0), ([0x1B, 0x5D, 0x9B, 0x6D], 4),
    ] as [([UInt8], Int)])
  func eightBitControlsCountOnlyInsideASequence(_ bytes: [UInt8], _ unfinished: Int) {
    var tracker = settled()
    tracker.consume(Data(bytes))
    #expect(Array(tracker.unfinished) == Array(bytes.prefix(unfinished)))
  }

  @Test(arguments: [
    ("\u{1B}[3\u{7}", "\u{1B}[3"), ("\u{1B}[3\r\n;5", "\u{1B}[3;5"), ("\u{1B}\n", "\u{1B}"), ("\u{1B}[3\u{18}", ""),
    ("\u{1B}]0;ti\u{1A}", ""), ("\u{1B}[3\u{1B}[5", "\u{1B}[5"), ("\u{1B}P+q5\u{7}", "\u{1B}P+q5\u{7}"),
    ("\u{1B}[3\u{7F}1", "\u{1B}[31"),
  ])
  func controlsInsideASequenceActAtOnceAndAreNotReplayed(_ text: String, _ unfinished: String) {
    var tracker = settled()
    tracker.consume(Data(text.utf8))
    #expect(tracker.unfinished == Data(unfinished.utf8))
  }

  @Test(arguments: [
    (["\u{1B}[?1049l"], true), (["\u{1B}[?1047l"], true), (["\u{1B}[?47l"], true), (["\u{1B}[?25;1049l"], true),
    (["\u{1B}[?1049;25l", "\u{1B}[m"], false), (["\u{1B}[?10", "49", "l"], true), (["\u{1B}[?1049lshell\r\n"], true),
    (["\u{1B}[?1049h"], false), (["\u{1B}[?25l"], false), (["\u{1B}[1049l"], false), (["\u{1B}[?2026l"], false),
    (["\u{1B}[?10490l"], false), (["\u{1B}[?1049$p"], false), (["\u{1B}]0;[?1049l\u{7}"], false),
    (["\u{1B}[?1049;25l"], true), (["\u{1B}[?1049;25r"], true), (["\u{1B}[?25;47;2026l"], true),
    (["\u{1B}[?1047;2026;25r"], true), (["\u{1B}[?1049l", "x"], false), (["\u{1B}[?1049r"], true),
    (["\u{1B}[?1047r"], true), (["\u{1B}[?47r"], true),
    (["\u{1B}[?25;1049r"], true), (["\u{1B}[?10", "49", "r"], true), (["\u{1B}[?1049s"], false),
    (["\u{1B}[?2026r"], false), (["\u{1B}[47r"], false), (["\u{1B}[1;47r"], false), (["\u{1B}[?1049$r"], false),
  ])
  func leavingTheAlternateScreenIsReportedForItsOwnOutput(_ outputs: [String], _ hasLeft: Bool) {
    var tracker = settled()
    for output in outputs { tracker.consume(Data(output.utf8)) }
    #expect(tracker.leftAlternateScreen == hasLeft)
  }

  typealias Certainty = DeviceEscapeTracker.Certainty

  @Test(
    arguments: [
      ([[]], [.unknown]),
      ([Array("\r\n ".utf8)], [.unknown]),
      ([Array("hello".utf8), Array("more".utf8)], [.likely, .likely]),
      ([Array("8".utf8)], [.likely]),
      ([Array(";5".utf8), Array("Hcd".utf8), [0x1B]], [.likely, .probable, .certain]),
      ([[0x9F], [0x98, 0x80], Array("cd".utf8)], [.likely, .likely, .probable]),
      ([Array("tle".utf8), [0x07], Array("cd".utf8), [0x18]], [.likely, .probable, .probable, .certain]),
      ([Array("0;tle\u{7}".utf8)], [.probable]),
      ([[0x07], Array("text\u{7}".utf8)], [.probable, .probable]),
      ([[0x1A], Array("text\u{7}".utf8)], [.certain, .certain]),
      ([[0xE4], [0xBD, 0x9C]], [.likely, .likely]),
    ] as [([[UInt8]], [Certainty])])
  func itGrowsSurerOfWhereTheViewerJoined(_ outputs: [[UInt8]], _ certainties: [Certainty]) {
    var tracker = DeviceEscapeTracker()
    #expect(tracker.certainty == .unknown)
    for (output, certainty) in zip(outputs, certainties) {
      tracker.consume(Data(output))
      #expect(tracker.certainty == certainty, "after \(output)")
    }
  }

  @Test(arguments: [
    ("ab", ""), ("5;5Hcd", ""), ("tle\u{7}cd\u{4F5C}", ""), ("\u{4F5C}", ""), ("b\u{1B}[3", "\u{1B}[3"),
    ("4e\u{1B}", "\u{1B}"), ("\u{7}4e\u{1B}\\", ""),
  ])
  func theEndIsKnownHoweverTheViewerJoined(_ output: String, _ unfinished: String) {
    var tracker = DeviceEscapeTracker()
    tracker.consume(Data(output.utf8))
    #expect(tracker.unfinished == Data(unfinished.utf8))
  }

  @Test
  func itNeverGrowsLessSureAndAtMostThreeTimesSurer() {
    var random = DeviceWatchRandom(state: 7)
    let parts: [[UInt8]] = [
      [0x1B], [0x07], [0x18], [0x80], [0x9F, 0x98], [0xF0], [0xE4, 0xBD], [0x35], [0x3B], [0x48], [0x20], [0x0A],
      [0xFF],
    ]
    var most = 0
    for _ in 0..<2_000 {
      var tracker = DeviceEscapeTracker()
      var rises = 0
      for _ in 0..<20 {
        let before = tracker.certainty
        tracker.consume(Data(parts.randomElement(using: &random) ?? []))
        #expect(tracker.certainty >= before)
        rises += tracker.certainty > before ? 1 : 0
      }
      #expect(rises <= 3)
      most = max(most, rises)
    }
    #expect(most == 3)
  }

  @Test
  func anUnfinishedLinkOfAFewHundredBytesIsReplayedWhole() {
    let link = "\u{1B}]8;id=build;https://example.com/runs/42?" + String(repeating: "step=compile&", count: 30)
    var tracker = settled()
    tracker.consume(Data(("text" + link).utf8))
    #expect(link.utf8.count == 431)
    #expect(tracker.unfinished == Data(link.utf8))
  }

  @Test
  func aLongStringIsReplayedOnlyToALimit() {
    var tracker = settled()
    tracker.consume(Data("\u{1B}]52;c;".utf8) + Data(repeating: 0x41, count: 100_000))
    #expect(tracker.unfinished.count == 4_096)
    #expect(tracker.unfinished.starts(with: Data("\u{1B}]52;c;".utf8)))
    tracker.consume(Data([0x07]))
    #expect(tracker.unfinished.isEmpty)
  }
}

nonisolated struct DeviceWatchRandom: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
