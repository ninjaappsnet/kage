import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateSayTests {
  private static let longest = "first" + String(repeating: "\n", count: 99) + String(repeating: "word ", count: 2979)

  func talk(
    draft: String = "", setAside: String = "", status: String = "idle", at events: [Int: TalkingClaude.Event] = [:],
    secondsBetweenReads: Double = 0, secondsToDraw: Double = 0, secondsLate: Double = 0,
    lettersBehindTheCursor: Int = 0, layout: TalkingClaude.Layout = .normal, suggestion: String = "",
    isListed: Bool = true,
    _ body: (TalkingClaude, SayChannel) async throws -> Void
  ) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    do {
      let claude = try await TalkingClaude.start(
        in: host, draft: draft, setAside: setAside, status: status, at: events,
        secondsBetweenReads: secondsBetweenReads, secondsToDraw: secondsToDraw, secondsLate: secondsLate,
        lettersBehindTheCursor: lettersBehindTheCursor, layout: layout, suggestion: suggestion, isListed: isListed)
      let channel = try await SayChannel.open(host, as: device)
      try await body(claude, channel)
      channel.stream.stop()
    } catch {
      await host.stopSession()
      host.shutdown()
      throw error
    }
    await host.stopSession()
    host.shutdown()
  }

  func arrived(_ texts: [String], at claude: TalkingClaude) async throws -> Bool {
    try await claude.host.eventually {
      claude.messages.map { $0.trimmingCharacters(in: .whitespaces) } == texts
    }
  }

  nonisolated static let texts = [
    "hello", "two\nlines", "!touch x", "/tmp/x.png is the file", "ends with \\", "wört 漢字 👩‍👩‍👧 " + "é",
    (1...40).map { "line \($0) of forty, which is a little longer than it needs to be" }.joined(separator: "\n"),
    String(repeating: "👩‍👩‍👧", count: 300), "a\n\n\n\n\nb", "a\n\u{0E33}b", "\u{0E33}b",
  ]

  @Test(.timeLimit(.minutes(2)), arguments: texts)
  func aMessageArrivesOnceAndAsOne(_ text: String) async throws {
    try await talk { (claude, channel) async throws in
      #expect(try await channel.say(text) == "typedAndReturned")
      #expect(try await arrived([text], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty && claude.answers.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["@FILE", "look at @FILE", "two\nlines @\"FILE\""])
  func aMessageThatEndsInAFileIsSentByItsReturn(_ text: String) async throws {
    try await talk { (claude, channel) async throws in
      let name = text.contains("\"") ? "a file.txt" : "file.txt"
      let message = text.replacing("FILE", with: try Self.picture(name, in: claude.host))
      #expect(try await channel.say(message) == "typedAndReturned")
      #expect(try await arrived([message], at: claude), "\(claude.draft)")
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      "IMAGE", "Look:\nIMAGE\nthanks", "\"IMAGE\" 'IMAGE'", "IMAGE IMAGE", "IMAGE\nIMAGE\n\nIMAGE and more",
      "Look: IMAGE",
      "fourteen byte\n  IMAGE  \nok",
    ])
  func thePathOfAnImageStaysAmongTheWords(_ text: String) async throws {
    try await talk { (claude, channel) async throws in
      for name in ["a.png", "my picture.PNG", "wört.JpEg"] {
        let message = text.replacing("IMAGE", with: try Self.picture(name, in: claude.host))
        #expect(try await channel.say(message) == "typedAndReturned")
        #expect(try await claude.host.eventually { claude.messages.count == 1 })
        #expect(try await arrived([message], at: claude), "\(claude.messages)")
        claude.forgetMessages()
      }
    }
  }

  private static func picture(_ name: String, in host: DeviceGateHost) throws -> String {
    let file = host.root.appending(path: name)
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
    return file.path(percentEncoded: false)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeKageKnowsNothingOfGetsItsMessageToo() async throws {
    try await talk(isListed: false) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
    }
  }

  nonisolated private static func lines(_ count: Int, of words: String) -> String {
    (1...count).map { "\(words)\($0)" }.joined(separator: "\n")
  }

  nonisolated static let drafts = [
    "[Pasted text #1 +29 lines]", "![Pasted text #2 +29 lines]", "half a thought", ".", "two\nlines", "ends with .",
    "!: x1", "!: x1\n: x2\n: x3",
    lines(40, of: "a thought "), "!" + lines(17, of: ": x"), "!" + lines(40, of: ": x"),
    "!: " + String(repeating: "word ", count: 600), String(repeating: "漢字 ", count: 600),
  ]

  @Test(.timeLimit(.minutes(2)), arguments: drafts + ["!"])
  func whatStandsHalfWrittenOnTheMacJoinsNoMessage(_ draft: String) async throws {
    try await talk(draft: draft) { (claude, channel) async throws in
      for text in ["hello from the phone", "and again"] {
        #expect(try await channel.say(text) == "typedAndReturned")
      }
      #expect(try await arrived(["hello from the phone", "and again"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      if draft != "!" { #expect(try await isKept(draft, by: claude), "\(claude.draft)") }
    }
  }

  /// A plain draft comes back after the Return, a shell draft stays set aside.
  func isKept(_ draft: String, by claude: TalkingClaude) async throws -> Bool {
    if draft.hasPrefix("!") { return try await claude.host.eventually { claude.setAside == draft } }
    return try await claude.host.eventually {
      claude.draft.trimmingCharacters(in: .whitespaces) == draft.trimmingCharacters(in: .whitespaces)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: drafts)
  func whatWasSetAsideOnTheMacBeforeJoinsNoMessage(_ setAside: String) async throws {
    try await talk(setAside: setAside) { (claude, channel) async throws in
      for text in ["hello from the phone", "and again"] {
        #expect(try await channel.say(text) == "typedAndReturned")
      }
      #expect(try await arrived(["hello from the phone", "and again"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      #expect(try await isKept(setAside, by: claude), "\(claude.draft)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["first", "!: first"], ["second", "!: second"])
  func noKeyIsPressedWhileTwoDraftsAreOnTheMac(_ setAside: String, _ draft: String) async throws {
    try await talk(draft: draft, setAside: setAside) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [".", ",", ";", ":"])
  func aMarkLeftBehindOverADraftSetAsideStopsNoMessage(_ mark: String) async throws {
    try await talk(draft: mark, setAside: "a thought") { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
      #expect(try await isKept("a thought", by: claude), "\(claude.draft)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func whatClaudeSuggestsInAnEmptyPromptIsNoDraft() async throws {
    try await talk(setAside: "a thought", suggestion: "write a poem") { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
      #expect(try await isKept("a thought", by: claude), "\(claude.draft)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func noKeyIsPressedWhenAListHidesWhetherADraftIsSetAside() async throws {
    try await talk(draft: "look at @/etc/hosts", setAside: "a thought") { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped promptUnreadable")
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.unknown])
  func noKeyIsPressedInAPromptKageCannotRead(_ layout: TalkingClaude.Layout) async throws {
    try await talk(draft: "!: x1", layout: layout) { (claude, channel) async throws in
      let start = ContinuousClock.now
      #expect(try await channel.say("hello") == "notTyped promptUnreadable")
      #expect(ContinuousClock.now - start < .seconds(5))
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.normal, .fullscreen], drafts.suffix(5))
  func aMessageTallerThanTheScreenArrivesAlone(_ layout: TalkingClaude.Layout, _ draft: String) async throws {
    let text = Self.lines(60, of: "line ") + String(repeating: "\n", count: 39) + "the end"
    try await talk(draft: draft, layout: layout) { (claude, channel) async throws in
      #expect(try await channel.say(text) == "typedAndReturned")
      #expect(try await arrived([text], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      #expect(try await isKept(draft, by: claude), "\(claude.draft)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func noReturnIsPressedForATallMessageWhenShellModeCannotBeRuledOut() async throws {
    try await talk(layout: .withoutItsLastRow) { (claude, channel) async throws in
      #expect(try await channel.say(Self.lines(40, of: "line ")) == "standsInPrompt promptDiffers")
      #expect(claude.messages.isEmpty && !claude.typed.contains("\r"))
    }
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [TalkingClaude.Event.getsALetterAtTheMac, .getsCtrlSAtTheMac], [2, 4, 20])
  func noReturnIsPressedWhenSomeoneAtTheMacChangesThePromptMeanwhile(
    _ event: TalkingClaude.Event, _ piece: Int
  ) async throws {
    try await talk(at: [piece: event]) { (claude, channel) async throws in
      #expect(try await channel.say(Self.lines(80, of: "line ")) == "standsInPrompt promptDiffers")
      #expect(claude.messages.isEmpty && !claude.typed.contains("\r"))
      #expect(claude.typed.components(separatedBy: "\u{1B}[200~").count - 1 == piece)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["", "!: x1\n: x2", "a thought"])
  func aScreenThatComesLateIsWaitedFor(_ draft: String) async throws {
    try await talk(setAside: draft, secondsToDraw: 0.3) { (claude, channel) async throws in
      #expect(try await channel.say("one\ntwo\nthree\nfour\nfive") == "typedAndReturned")
      #expect(try await arrived(["one\ntwo\nthree\nfour\nfive"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func theLongestMessageArrivesWithinTenSecondsWhileClaudeRunsTools() async throws {
    try await talk(status: "busy", at: [0: .reportsToolsTwiceASecond]) { (claude, channel) async throws in
      #expect(Self.longest.utf8.count == 14_999)
      let start = ContinuousClock.now
      #expect(try await channel.say(Self.longest) == "typedAndReturned")
      #expect(ContinuousClock.now - start < .seconds(10))
      #expect(try await arrived([Self.longest.trimmingCharacters(in: .whitespaces)], at: claude))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aSlowClaudeIsGivenTheTimeItNeedsToTakeEveryPiece() async throws {
    let text = (1...12).map { "line \($0)" }.joined(separator: "\n")
    try await talk(secondsBetweenReads: 0.2) { (claude, channel) async throws in
      #expect(try await channel.say(text) == "typedAndReturned")
      #expect(try await arrived([text], at: claude), "\(claude.messages)")
    }
  }

  nonisolated static let refused: [(String, String)] = [
    ("/clear", "command"), ("  /model opus", "command"), ("/compact\nand more", "command"), ("/", "command"),
    ("\u{200B}/clear", "command"), ("/cl\u{200B}ear", "command"), ("\u{3164}/clear", "command"),
    (String(repeating: "a", count: 15_001), "tooLong"), (String(repeating: "é", count: 7_501), "tooLong"),
    ("a" + String(repeating: "\n", count: 99) + "\nb", "tooLong"), (" \n\t", "empty"), ("\u{1B}", "empty"),
  ]

  @Test(.timeLimit(.minutes(2)))
  func whatIsNoMessageIsRefusedBeforeAnythingIsTyped() async throws {
    try await talk(draft: "draft") { (claude, channel) async throws in
      for (text, reason) in Self.refused {
        #expect(try await channel.say(text) == "notTyped \(reason)", "\(text.prefix(20))")
      }
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude))
      #expect(claude.typed.contains("hello") && !claude.typed.contains("clear"))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingInATextEndsThePasteOrPressesAKey() async throws {
    try await talk { (claude, channel) async throws in
      #expect(try await channel.say("a\u{1B}[201~\rtouch x\u{3}\r\nb\u{9B}c") == "typedAndReturned")
      #expect(try await arrived(["a[201~\ntouch x\nbc"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aMessageIsTypedOnceHoweverOftenItsLineComes() async throws {
    try await talk { (claude, channel) async throws in
      let id = try channel.send("once")
      #expect(await channel.answer(to: id) == "typedAndReturned")
      try channel.send("once", id: id)
      #expect(try await channel.say("next") == "typedAndReturned")
      #expect(try await arrived(["once", "next"], at: claude), "\(claude.messages)")
      #expect(channel.answers(to: id) == ["typedAndReturned"])
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func messagesFromTwoChannelsNeverMix() async throws {
    let text = (1...20).map { "line \($0)" }.joined(separator: "\n")
    try await talk { (claude, first) async throws in
      let device = try claude.host.addDevice(name: "Second")
      let second = try await SayChannel.open(claude.host, as: device)
      let ids = (try first.send("first\n" + text), try second.send("second\n" + text))
      #expect(await first.answer(to: ids.0) == "typedAndReturned")
      #expect(await second.answer(to: ids.1) == "typedAndReturned")
      let isWhole = try await claude.host.eventually { claude.messages.count == 2 }
      #expect(isWhole)
      #expect(
        Set(claude.messages.map { $0.trimmingCharacters(in: .whitespaces) })
          == ["first\n" + text, "second\n" + text])
      second.stream.stop()
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [("waiting", "waiting"), ("none", "notReady"), ("a state of tomorrow", "notReady")])
  func nothingIsTypedUnlessClaudeSaysItIsIdleOrBusy(_ status: String, _ reason: String) async throws {
    try await talk(status: status) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped \(reason)")
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [TalkingClaude.Event.ends, .suspends])
  func nothingIsTypedWhenTheShellHasTheTerminal(_ event: TalkingClaude.Event) async throws {
    try await talk(at: [0: event]) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped notRunning")
      #expect(try await !claude.host.screen().contains("hello"))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingIsTypedIntoAnotherConversation() async throws {
    try await talk { (claude, channel) async throws in
      #expect(try await channel.say("hello", conversation: FakeClaude.second) == "notTyped otherConversation")
      #expect(claude.typed.isEmpty)
      #expect(try await channel.say("hello", conversation: FakeClaude.first) == "typedAndReturned")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingIsTypedWhileToolsKeepComing() async throws {
    try await talk(status: "busy", at: [0: .reportsToolsWithoutPause]) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped toolsKeepComing")
      #expect(claude.typed.isEmpty)
    }
  }

  private static func fourPieces(touching host: DeviceGateHost) -> String {
    (["touch \(host.root.path())m"] + (2...9).map { "line \($0)" }).joined(separator: "\n")
  }

  nonisolated static let interruptions: [(TalkingClaude.Event, String)] = [
    (.waits, "waiting"), (.reportsThenWaits, "waiting"), (.saysBlockedThenWaits, "waiting"),
    (.ends, "notRunning"), (.suspends, "notRunning"), (.clears, "otherConversation"),
    (.reportsToolsWithoutPause, "toolsKeepComing"), (.readsNoMore, "outOfTime"),
  ]

  private static func whatTheMacSaw(
    _ event: TalkingClaude.Event, at piece: Int, answer: String?, after took: Duration, _ claude: TalkingClaude
  ) async throws -> String {
    let screen = (try? await claude.host.screen()) ?? "no screen"
    return [
      "\(event) at \(piece): \(answer ?? "no answer") after \(took)", "typed \(claude.typed.debugDescription)",
      "prompt \(claude.prompt.debugDescription), aside \(claude.setAside.debugDescription)",
      "messages \(claude.messages), commands \(claude.commands), answers \(claude.answers)", "screen:\n\(screen)",
    ].joined(separator: "\n")
  }

  @Test(.timeLimit(.minutes(3)), arguments: interruptions, [TalkingClaude.beforeTheKeys, 1, 4])
  func noReturnIsPressedAfterALookThatSpeaksAgainstIt(
    _ interruption: (TalkingClaude.Event, String), _ piece: Int
  ) async throws {
    try await talk(at: [piece: interruption.0]) { (claude, channel) async throws in
      let text = Self.fourPieces(touching: claude.host)
      let start = ContinuousClock.now
      let outcome = piece == TalkingClaude.beforeTheKeys ? "keysOnly" : "standsInPrompt"
      let answer = try await channel.say(text)
      let took = ContinuousClock.now - start
      let seen = try await Self.whatTheMacSaw(interruption.0, at: piece, answer: answer, after: took, claude)
      #expect(answer == "\(outcome) \(interruption.1)", "\(seen)")
      #expect(took < .seconds(12), "\(seen)")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty && !claude.answers.contains("Return"), "\(seen)")
      #expect(!claude.typed.hasSuffix("\r"), "\(seen)")
      #expect(claude.typed.components(separatedBy: "\u{1B}[200~").count - 1 <= max(piece, 0), "\(seen)")
      let files = try FileManager.default.contentsOfDirectory(atPath: claude.host.root.path())
      #expect(!files.contains("m"), "\(seen)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func theFourthPieceIsTheLastOneOfThatText() async throws {
    try await talk { (claude, channel) async throws in
      let text = Self.fourPieces(touching: claude.host)
      #expect(try await channel.say(text) == "typedAndReturned")
      #expect(try await arrived([text], at: claude))
      #expect(claude.typed.components(separatedBy: "\u{1B}[200~").count - 1 == 4)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aMessageWhoseChannelIsGoneIsNotBegunLater() async throws {
    try await talk(status: "busy", at: [0: .reportsToolsWithoutPause]) { (claude, channel) async throws in
      try channel.send("hello")
      try channel.stream.closeInput()
      #expect(await channel.stream.exitStatus() == 0)
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aMessageHalfTypedWhenTheChannelGoesIsFinished() async throws {
    let text = (1...12).map { "line \($0)" }.joined(separator: "\n")
    try await talk(secondsBetweenReads: 0.1) { (claude, channel) async throws in
      try channel.send(text)
      try #require(try await claude.host.eventually { claude.typed.contains("line 1") })
      try channel.stream.closeInput()
      #expect(try await arrived([text], at: claude), "\(claude.messages)")
      #expect(await channel.stream.exitStatus() == 0)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aLineThatIsNoMessageEndsTheChannel() async throws {
    try await talk { (claude, channel) async throws in
      try channel.stream.send(Data("{\"text\":\"hello\"}\n".utf8))
      #expect(await channel.stream.exitStatus() == 77)
      #expect(claude.typed.isEmpty)
    }
  }
}
