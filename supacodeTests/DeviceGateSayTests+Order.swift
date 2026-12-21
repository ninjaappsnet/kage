import Foundation
import Testing

@testable import supacode

extension DeviceGateSayTests {
  private final class Bench {
    enum Step: Equatable {
      case caughtUp
      case sawTheScreen(isStyled: Bool)
      case looked
      case remembered(Unicode.Scalar?)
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
    var atScreen: (Int) -> Void = { _ in }
    var draws: ([Data]) -> String = Bench.prompt
    var readsWhatIsWritten = true
    var isWanted = true
    var keepsMarks: (Unicode.Scalar?) -> Bool = { _ in true }
    var screenTakes: Duration = .zero
    private let opened = ContinuousClock.now - .seconds(1)

    nonisolated deinit {}

    var looks: Int { steps.count { $0 == .looked } }
    var screensSeen: Int { steps.count { if case .sawTheScreen = $0 { true } else { false } } }
    var written: [Data] {
      steps.compactMap { step in
        guard case .wrote(let keys) = step else { return nil }
        return keys
      }
    }

    var remembered: [Unicode.Scalar?] {
      steps.compactMap { step in
        guard case .remembered(let mark) = step else { return nil }
        return mark
      }
    }

    nonisolated static func text(_ keys: Data) -> String { String(bytes: keys, encoding: .utf8) ?? "" }

    /// The prompt after these writes when nothing else, or this draft, stood in it.
    nonisolated static func prompt(after writes: [Data]) -> String { prompt(of: "", after: writes) }

    nonisolated static func prompt(of draft: String, after writes: [Data], takesCtrlS: Bool = true) -> String {
      var standing = draft.unicodeScalars
      for keys in writes.map(text) {
        let paste = keys.range(of: "\u{1B}[200~")
        for key in keys[..<(paste?.lowerBound ?? keys.endIndex)].unicodeScalars {
          switch key {
          case "\u{7F}": _ = standing.popLast()
          case "\u{13}", "\u{15}": if takesCtrlS || key == "\u{15}" { standing.removeAll() }
          default: standing.append(key)
          }
        }
        if let paste, let end = keys.range(of: "\u{1B}[201~") {
          standing.append(contentsOf: keys[paste.upperBound..<end.lowerBound].unicodeScalars)
        }
      }
      return screen(of: String(standing))
    }

    nonisolated static func screen(of standing: String) -> String {
      let line = String(repeating: "─", count: 20)
      let rows = standing.replacing("\n", with: "\n  ")
      return ["", line, "❯\u{A0}" + rows, line, "  ⏸ manual mode on"].joined(separator: "\n")
    }

    func type(_ text: String, after lastMark: Unicode.Scalar? = nil) -> DeviceSayOutcome? {
      let typing = DeviceSayTyping(
        now: { self.now },
        catchUp: { deadline in
          self.steps.append(.caughtUp)
          return self.now < deadline ? self.atCatchUp(self.steps.count { $0 == .caughtUp }) : .outOfTime
        },
        screen: { isStyled, deadline in
          self.steps.append(.sawTheScreen(isStyled: isStyled))
          self.now += self.screenTakes
          self.atScreen(self.screensSeen)
          return self.now < deadline ? .success(self.draws(self.written)) : .failure(.outOfTime)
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
        remember: {
          self.steps.append(.remembered($0))
          return self.keepsMarks($0)
        },
        isTaken: {
          if self.readsWhatIsWritten { self.steps.append(.sawItTaken) }
          return self.readsWhatIsWritten
        }, isWanted: { self.isWanted })
      return typing.type(DeviceSayText(text), after: lastMark, by: now + DeviceSayText.mostTime)
    }
  }

  private static let twoPieces = "a text of 28 bytes and more\nline 2\nline 3\nline 4\nline 5"
  private static func writes(of text: String) -> [Data] {
    let pieces = DeviceSayText(text).pieces.map { Bench.text(DeviceSayText.pasted($0)) }
    return ([".", "\u{7F}" + pieces[0]] + pieces.dropFirst() + ["\r"]).map { Data($0.utf8) }
  }

  @Test func everyWriteFollowsALookAtScreenAndStateAndTheNextLookFollowsTheEndOfTheWrite() {
    let bench = Bench()
    #expect(bench.type(Self.twoPieces) == .typedAndReturned)
    let writes = Self.writes(of: Self.twoPieces)
    #expect(writes.count == 4)
    let steps = writes.enumerated().flatMap { index, keys -> [Bench.Step] in
      [
        .caughtUp, .caughtUp, .sawItTaken, .listened(DeviceSayTyping.pause), .sawTheScreen(isStyled: index == 0),
        .looked, .remembered("."), .wrote(keys),
      ]
    }
    #expect(bench.steps == steps)
  }

  @Test(arguments: [DeviceSayObstacle.waiting, .notRunning, .notReady, .otherConversation], 1...4)
  func nothingIsWrittenAfterALookThatSpeaksAgainstIt(_ obstacle: DeviceSayObstacle, _ look: Int) {
    let bench = Bench()
    bench.atLook = { $0 == look ? obstacle : nil }
    let outcomes = [DeviceSayOutcome.notTyped, DeviceSayOutcome.keysOnly, DeviceSayOutcome.standsInPrompt]
    #expect(bench.type(Self.twoPieces) == outcomes[min(look, 3) - 1](obstacle))
    #expect(bench.written == Array(Self.writes(of: Self.twoPieces).prefix(look - 1)))
    #expect(bench.steps.last == .looked)
  }

  @Test(arguments: 1...4)
  func aReportHoldsTheNextWriteBackForAQuarterOfASecondAndThenItLooksAgain(_ look: Int) throws {
    let bench = Bench()
    bench.atScreen = { [weak bench] count in
      guard let bench, count == look else { return }
      bench.reportedAt = bench.now - .milliseconds(10)
    }
    #expect(bench.type(Self.twoPieces) == .typedAndReturned)
    #expect(bench.looks == 5)
    let held = try #require(bench.steps.firstIndex(of: .listened(.milliseconds(240))))
    #expect(Array(bench.steps[(held + 1)...(held + 2)]) == [.sawTheScreen(isStyled: look == 1), .looked])
    #expect(bench.steps[..<held].count(where: \.isWrite) == look - 1)
  }

  @Test(arguments: [5, 10, 20, 30, 50, 100, 200, 300], 1...4)
  func toolsThatKeepComingUntilTheTimeRunsOutAreTheReason(_ screenTakes: Int, _ look: Int) {
    let bench = Bench()
    bench.screenTakes = .milliseconds(screenTakes)
    bench.atScreen = { [weak bench] count in
      guard let bench, count >= look else { return }
      bench.reportedAt = bench.now
    }
    let outcomes = [DeviceSayOutcome.notTyped, DeviceSayOutcome.keysOnly, DeviceSayOutcome.standsInPrompt]
    #expect(bench.type(Self.twoPieces) == outcomes[min(look, 3) - 1](.toolsKeepComing))
    #expect(bench.written.count == look - 1)
  }

  @Test(arguments: [5, 50, 100, 200, 300])
  func toolsThatComeAfterAnUnreadablePromptAndKeepComingAreTheReason(_ screenTakes: Int) {
    let bench = Bench()
    bench.screenTakes = .milliseconds(screenTakes)
    bench.draws = { $0.count >= 2 ? "" : Bench.prompt(after: $0) }
    bench.atScreen = { [weak bench] count in
      guard let bench, count >= 4 else { return }
      bench.reportedAt = bench.now
    }
    #expect(bench.type(Self.twoPieces) == .standsInPrompt(.toolsKeepComing))
    #expect(bench.written.count == 2)
  }

  @Test(arguments: [5, 50, 100, 200, 300])
  func aPromptUnreadableAfterToolsThatStoppedIsTheReason(_ screenTakes: Int) {
    let bench = Bench()
    bench.screenTakes = .milliseconds(screenTakes)
    bench.draws = { $0.count >= 2 ? "" : Bench.prompt(after: $0) }
    bench.atScreen = { [weak bench] count in
      guard let bench, count == 3 else { return }
      bench.reportedAt = bench.now
    }
    #expect(bench.type(Self.twoPieces) == .standsInPrompt(.promptUnreadable))
    #expect(bench.written.count == 2)
  }

  @Test(arguments: [0, 1, 2])
  func aTerminalThatTakesNothingEndsItWithinTheTimeItIsGiven(_ writes: Int) {
    let bench = Bench()
    bench.atCatchUp = { [weak bench] _ in
      guard let bench else { return nil }
      bench.readsWhatIsWritten = bench.written.count < writes
      return nil
    }
    let start = bench.now
    let outcomes = [DeviceSayOutcome.notTyped, DeviceSayOutcome.keysOnly, DeviceSayOutcome.standsInPrompt]
    #expect(bench.type(Self.twoPieces) == outcomes[writes](.outOfTime))
    #expect(bench.now - start <= DeviceSayText.mostTime + .milliseconds(1))
    #expect(bench.written.count == writes)
  }

  @Test func aPromptThatCannotBeReadIsLookedAtForTwoSecondsBeforeTheFirstKey() {
    let bench = Bench()
    bench.draws = { _ in "  1. Yes\n  2. No" }
    let start = bench.now
    #expect(bench.type("hello") == .notTyped(.promptUnreadable))
    #expect((.milliseconds(1900)...(.milliseconds(2100))).contains(bench.now - start))
    #expect(bench.written.isEmpty)
  }

  @Test func aScreenThatNeverShowsTheMarkEndsItWithinTheTimeItIsGiven() {
    let bench = Bench()
    bench.draws = { _ in Bench.screen(of: "") }
    bench.atScreen = { [weak bench] _ in bench?.now += .seconds(2) }
    let start = bench.now
    #expect(bench.type("hello") == .keysOnly(.promptUnreadable))
    #expect(bench.now - start < DeviceSayText.mostTime + .seconds(2))
    #expect(bench.written.count == 1)
  }

  @Test func aPromptThatNeverClearsGetsNoWord() {
    let bench = Bench()
    bench.draws = { Bench.prompt(of: "a thought", after: $0, takesCtrlS: false) }
    #expect(bench.type("hello") == .notTyped(.promptDiffers))
    let written = bench.written.map(Bench.text)
    #expect(written.prefix(3) == [".", "\u{7F}\u{13},", ";"])
    #expect(written.last == "\u{7F}\u{7F}" && written.count <= 12, "\(written)")
    #expect(!written.contains { $0.contains("\u{1B}") })
  }

  @Test(arguments: ["", "a draft", "two\nlines"])
  func noKeyThatCouldLoseAnythingIsChosenFromAnOldScreen(_ old: String) {
    let bench = Bench()
    bench.draws = { $0.isEmpty ? Bench.screen(of: old) : Bench.prompt(of: "what really stands there", after: $0) }
    #expect(bench.type("hello") == .typedAndReturned)
    #expect(bench.written.map(Bench.text).prefix(3) == [".", ",", "\u{7F}\u{7F}\u{13};"])
  }

  @Test func anOldScreenThatHappensToEndInTheMarkIsNoProof() {
    let bench = Bench()
    bench.draws = { writes in
      switch writes.count {
      case 0: Bench.screen(of: "")
      case 1: Bench.screen(of: "a draft,")
      default: Bench.prompt(of: "what really stands there", after: writes)
      }
    }
    #expect(bench.type("hello", after: ".") == .typedAndReturned)
    #expect(bench.written.map(Bench.text).prefix(4) == [",", ";", ":", "\u{7F}\u{7F}\u{7F}\u{13}."])
  }

  @Test(arguments: [false, true])
  func marksTakenBackAreLeftUnsaidOnlyOnceTheyAreSeenGone(_ areSeenGone: Bool) {
    let bench = Bench()
    bench.draws = { writes in
      guard !writes.isEmpty else { return Bench.screen(of: "") }
      return Bench.prompt(of: "x", after: areSeenGone ? writes : Array(writes.prefix(2))) + "   draft stashed"
    }
    #expect(bench.type("hello") == (areSeenGone ? .notTyped(.twoDrafts) : .keysOnly(.twoDrafts)))
    #expect(bench.written.map(Bench.text) == [".", ",", "\u{7F}\u{7F}"])
  }

  @Test func aScreenThatStaysOldGetsMarksOnly() {
    let bench = Bench()
    bench.draws = { _ in Bench.screen(of: "what stood there before.") }
    #expect(bench.type("hello") == .keysOnly(.promptUnreadable))
    #expect(bench.written.map(Bench.text) == [","])
  }

  @Test func theMarkIsNotALetterThatAlreadyEndsThePrompt() {
    let bench = Bench()
    bench.draws = { Bench.prompt(of: "a thought.", after: $0) }
    #expect(bench.type("hello") == .typedAndReturned)
    #expect(bench.written.map(Bench.text).prefix(2) == [",", "\u{7F}\u{13};"])
  }

  @Test func everyWriteIsPrecededByTheMarkThatWillBeTheLastOneThen() {
    let bench = Bench()
    #expect(bench.type("a first line\nthat ends in ;", after: ":") == .typedAndReturned)
    #expect(bench.written.first == Data(".".utf8))
    #expect(bench.remembered == [".", ";", ";"])
  }

  @Test(arguments: 1...4)
  func nothingIsWrittenWhenItsLastMarkCannotBeKept(_ write: Int) {
    let bench = Bench()
    bench.keepsMarks = { [weak bench] _ in bench.map { $0.remembered.count != write } ?? false }
    let outcomes = [DeviceSayOutcome.notTyped, DeviceSayOutcome.keysOnly, DeviceSayOutcome.standsInPrompt]
    #expect(bench.type(Self.twoPieces) == outcomes[min(write, 3) - 1](.markUnknown))
    #expect(bench.written == Array(Self.writes(of: Self.twoPieces).prefix(write - 1)))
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
    var typed = ""
    for (index, piece) in DeviceSayText(text).pieces.enumerated() {
      let write = DeviceSayText.pasted(piece)
      #expect(write == Data("\u{1B}[200~\(piece)\u{1B}[201~".utf8))
      #expect(write.count <= (index == 0 ? 59 : 900))
      #expect(!piece.isEmpty && piece.utf16.count <= 700)
      #expect(piece.unicodeScalars.count { $0 == "\n" } <= 2)
      typed.unicodeScalars.append(contentsOf: piece.unicodeScalars)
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
