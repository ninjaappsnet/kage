import Foundation
import Testing

@testable import supacode

extension DeviceGateSayTests {
  private final class Bench {
    enum Step: Equatable {
      case caughtUp
      case looked
      case wrote(Data)
      case listened(Duration)
      case sawItTaken

      var isWrite: Bool { if case .wrote = self { true } else { false } }
    }

    var steps: [Step] = []
    var now = ContinuousClock.now
    var reportedAt: ContinuousClock.Instant?
    var atLook: (Int) -> DeviceSayObstacle? = { _ in nil }
    var atCatchUp: (Int) -> DeviceSayObstacle? = { _ in nil }
    var readsWhatIsWritten = true
    var isWanted = true
    private let opened = ContinuousClock.now - .seconds(1)

    nonisolated deinit {}

    var looks: Int { steps.count { $0 == .looked } }
    var written: [Data] {
      steps.compactMap { step in
        guard case .wrote(let keys) = step else { return nil }
        return keys
      }
    }

    func type(_ text: String) -> DeviceSayOutcome? {
      let typing = DeviceSayTyping(
        now: { self.now },
        catchUp: { deadline in
          self.steps.append(.caughtUp)
          return self.now < deadline ? self.atCatchUp(self.steps.count { $0 == .caughtUp }) : .outOfTime
        },
        listen: {
          self.steps.append(.listened($0))
          self.now += $0
        }, quietSince: { self.reportedAt ?? self.opened },
        look: {
          self.steps.append(.looked)
          return self.atLook(self.looks)
        },
        write: {
          self.steps.append(.wrote($0))
          return true
        },
        isTaken: {
          if self.readsWhatIsWritten { self.steps.append(.sawItTaken) }
          return self.readsWhatIsWritten
        }, isWanted: { self.isWanted })
      return typing.type(DeviceSayText(text), by: now + DeviceSayText.mostTime)
    }
  }

  private static let fourWrites = "a text of 14 bytes and more\nline 2\nline 3\nline 4\nline 5"

  @Test func everyWriteFollowsALookAndTheNextLookFollowsTheEndOfTheWrite() {
    let bench = Bench()
    #expect(bench.type(Self.fourWrites) == .typedAndReturned)
    let writes = DeviceSayText(Self.fourWrites).writes
    #expect(writes.count == 3)
    let piece: (Data) -> [Bench.Step] = {
      [
        .caughtUp, .looked, .wrote($0), .caughtUp, .caughtUp, .sawItTaken, .listened(DeviceSayTyping.pause),
      ]
    }
    #expect(bench.steps == writes.flatMap(piece) + [.caughtUp, .looked, .wrote(Data([0x0D]))])
  }

  @Test(arguments: [DeviceSayObstacle.waiting, .notRunning, .notReady, .otherConversation], 1...4)
  func nothingIsWrittenAfterALookThatSpeaksAgainstIt(_ obstacle: DeviceSayObstacle, _ look: Int) {
    let bench = Bench()
    bench.atLook = { $0 == look ? obstacle : nil }
    #expect(bench.type(Self.fourWrites) == (look == 1 ? .notTyped(obstacle) : .standsInPrompt(obstacle)))
    #expect(bench.written == Array(DeviceSayText(Self.fourWrites).writes.prefix(look - 1)))
    #expect(bench.steps.last == .looked)
  }

  @Test(arguments: 1...4)
  func aReportHoldsTheNextWriteBackForAQuarterOfASecondAndThenItLooksAgain(_ look: Int) throws {
    let bench = Bench()
    bench.atCatchUp = { [weak bench] count in
      guard let bench else { return nil }
      if count == (look - 1) * 3 + 1 { bench.reportedAt = bench.now - .milliseconds(10) }
      return nil
    }
    #expect(bench.type(Self.fourWrites) == .typedAndReturned)
    #expect(bench.looks == 5)
    let held = try #require(bench.steps.firstIndex(of: .listened(.milliseconds(240))))
    #expect(Array(bench.steps[(held + 1)...(held + 2)]) == [.caughtUp, .looked])
    #expect(bench.steps[..<held].count(where: \.isWrite) == look - 1)
  }

  @Test func aTerminalThatTakesNothingEndsItWithinTheTimeItIsGiven() {
    let bench = Bench()
    bench.readsWhatIsWritten = false
    let start = bench.now
    #expect(bench.type("hello") == .standsInPrompt(.outOfTime))
    #expect(bench.now - start <= DeviceSayText.mostTime + .milliseconds(1))
    #expect(bench.written.count == 1)
  }

  @Test func aMessageNobodyWantsAnyMoreIsNotBegun() {
    let bench = Bench()
    bench.isWanted = false
    #expect(bench.type("hello") == nil)
    #expect(bench.written.isEmpty)
  }

  nonisolated static let anyTexts =
    texts + [
      "x", "👩‍👩‍👧‍👦 first", String(repeating: "漢", count: 4000), String(repeating: "a\u{301}", count: 3000),
      "e" + String(repeating: "\u{301}", count: 2000), String(repeating: "\n", count: 98) + "x",
      "a" + String(repeating: "\n", count: 98) + "b", "\\", String(repeating: "word ", count: 2999),
      "/a.png", "/tmp/a.png /b.jpeg\n\"/c c.GIF\"\n\nx /d.webp", String(repeating: "/a/b c.png\n", count: 99) + "z",
    ]

  @Test(arguments: anyTexts)
  func everyWriteStaysWithinWhatClaudeTakesAsTyped(_ text: String) throws {
    let words = DeviceSayText(text).words
    let writes = DeviceSayText(text).writes
    let marks = (start: "\u{1B}[200~", end: "\u{1B}[201~")
    let keys = " \u{13}" + String(repeating: "\u{15}", count: 31) + "\u{7F}"
    var typed = ""
    for (index, write) in writes.enumerated() {
      let start = Data(((index == 0 ? keys : "") + marks.start).utf8)
      try #require(write.starts(with: start) && write.suffix(6) == Data(marks.end.utf8))
      #expect(write.count <= (index == 0 ? 60 : 900))
      let pasted = try #require(String(bytes: write.dropFirst(start.count).dropLast(6), encoding: .utf8))
      #expect(!pasted.isEmpty && pasted.utf16.count <= 700)
      #expect(pasted.unicodeScalars.count { $0 == "\n" } <= 2)
      typed.unicodeScalars.append(contentsOf: pasted.unicodeScalars)
    }
    #expect(Array(typed.utf8) == Array((" " + words + " ").utf8))
  }

  @Test func reportsAreFoundHoweverTheOutputIsCut() {
    let tool = "\u{1B}]3008;start=claude;event=busy;pid=1\u{1B}\\"
    let question = "\u{1B}]3008;start=claude;event=awaiting_input\u{7}"
    let blocked = "\u{1B}]7501;state=blocked:app=claude-code:kind=permission:msg=aGk=\u{7}"
    let others = [
      "\u{1B}]3008;start=claude;event=idle\u{1B}\\", "\u{1B}]3008;start=codex;event=busy\u{1B}\\",
      "\u{1B}]7501;state=working:app=claude-code\u{7}", "\u{1B}]7501;state=done:app=claude-code\u{7}",
      "\u{1B}]0;state=blocked event=busy\u{7}", "3008;start=claude;event=busy",
    ]
    let now = ContinuousClock.now
    for (report, isReport) in [tool, question, blocked].map({ ($0, true) }) + others.map({ ($0, false) }) {
      let output = Data(("text\u{1B}[1m\u{1B}]0;title\u{7}" + report + "more\u{1B}").utf8)
      for cut in 0...output.count {
        var reports = ClaudeReports()
        reports.read(output.prefix(cut), at: now)
        reports.read(output.dropFirst(cut), at: now)
        #expect((reports.last == now) == isReport, "\(report.debugDescription) cut at \(cut)")
      }
    }
    var reports = ClaudeReports()
    reports.read(Data("\u{1B}]0;".utf8) + Data(repeating: 0x61, count: 5000), at: now)
    reports.read(Data(tool.utf8), at: now)
    #expect(reports.last == now)
  }
}
