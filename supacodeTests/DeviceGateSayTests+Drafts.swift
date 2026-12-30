import Foundation
import Testing

@testable import supacode

extension DeviceGateSayTests {
  nonisolated struct Drafts: CustomTestStringConvertible, Sendable {
    var standing = ""
    var setAside = ""

    var testDescription: String {
      "standing \(standing.prefix(12).debugDescription), aside \(setAside.debugDescription)"
    }
  }

  nonisolated private static let fortyRows = String(repeating: "\n", count: 40)
  nonisolated private static let one = [
    Drafts(standing: "a thought"), Drafts(standing: "!: x1\n: x2"), Drafts(setAside: "a thought"),
    Drafts(setAside: "!: x1\n: x2"),
  ]
  /// A draft that stands there is set aside by a write of its own.
  nonisolated private static func beforeTheWords(with drafts: Drafts) -> Int {
    TalkingClaude.beforeWrite(drafts.standing.isEmpty ? 2 : 3)
  }
  nonisolated private static let sevenLines = "one\n2\n3\n4\n5\n6\n7"
  nonisolated private static let itsFirstPiece = " one\n2\n3"

  private func areUntouched(_ drafts: Drafts, by claude: TalkingClaude) async throws -> Bool {
    try await claude.host.eventually { claude.prompt == drafts.standing && claude.setAside == drafts.setAside }
  }

  private func whatHappened(to claude: TalkingClaude, over channel: SayChannel) -> String {
    let process = RunningProcess.of(claude.pid).map { "\($0)" } ?? "gone"
    return "typed \(claude.typed.debugDescription), gate runs \(channel.stream.isRunning), Claude \(process), "
      + "gate's errors \(channel.stream.errorText.debugDescription)"
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.normal, .fullscreen],
    [("second", "first"), ("second", "!: first"), ("!: second", "first"), ("!: second", "!: first")])
  func aDraftWhoseRowsInSightAreEmptyIsStillADraft(
    _ layout: TalkingClaude.Layout, _ texts: (String, String)
  ) async throws {
    let drafts = Drafts(standing: texts.0 + Self.fortyRows, setAside: texts.1)
    try await talk(draft: drafts.standing, setAside: drafts.setAside, layout: layout) {
      (claude, channel) async throws in
      let answer = try await channel.say("hello")
      #expect(answer == "notTyped twoDrafts", "\(whatHappened(to: claude, over: channel))")
      #expect(try await areUntouched(drafts, by: claude), "\(claude.prompt) \(claude.setAside)")
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.normal, .fullscreen],
    [
      Drafts(standing: "second"), Drafts(standing: "!: second"), Drafts(setAside: "second"),
      Drafts(setAside: "!: second"),
    ])
  func aDraftThatEndsInEmptyRowsJoinsNoMessage(_ layout: TalkingClaude.Layout, _ texts: Drafts) async throws {
    let draft = texts.standing + texts.setAside + Self.fortyRows
    try await talk(
      draft: texts.standing.isEmpty ? "" : draft, setAside: texts.setAside.isEmpty ? "" : draft, layout: layout
    ) { (claude, channel) async throws in
      for text in ["hello", "and again"] { #expect(try await channel.say(text) == "typedAndReturned") }
      #expect(try await arrived(["hello", "and again"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      #expect(try await isKept(draft, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: zip(one, [0.05, 0.3, 0.1, 0.1]))
  func aMessageAfterOneThatClaudeTookTooLateLosesNoDraft(_ drafts: Drafts, _ secondsLate: Double) async throws {
    try await talk(
      draft: drafts.standing, setAside: drafts.setAside,
      at: [Self.beforeTheWords(with: drafts): .takesNothingForElevenSeconds],
      secondsLate: secondsLate
    ) { (claude, channel) async throws in
      #expect(try await channel.say(Self.sevenLines) == "standsInPrompt outOfTime")
      #expect(try await channel.say("two") == "notTyped twoDrafts")
      let left = Drafts(standing: Self.itsFirstPiece, setAside: drafts.standing + drafts.setAside)
      #expect(try await areUntouched(left, by: claude), "\(claude.prompt) \(claude.setAside)")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: one, [0.1, 0.3])
  func aMessageFromAnotherDeviceRightAfterAClearLosesNoDraft(_ drafts: Drafts, _ secondsLate: Double) async throws {
    try await talk(
      draft: drafts.standing, setAside: drafts.setAside, at: [Self.beforeTheWords(with: drafts): .clears],
      secondsLate: secondsLate
    ) { (claude, first) async throws in
      let second = try await SayChannel.open(claude.host, as: try claude.host.addDevice(name: "Second"))
      let stopped = try first.send(Self.sevenLines)
      #expect(try await claude.host.eventually { !claude.typed.isEmpty })
      let next = try second.send("two", conversation: FakeClaude.second + ":12:34")
      #expect(await first.answer(to: stopped) == "standsInPrompt otherConversation")
      #expect(await second.answer(to: next) == "notTyped twoDrafts")
      let left = Drafts(standing: Self.itsFirstPiece, setAside: drafts.standing + drafts.setAside)
      #expect(try await areUntouched(left, by: claude), "\(claude.prompt) \(claude.setAside)")
      second.stream.stop()
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [Drafts()] + one, [0.1, 0.3])
  func messagesWithoutAPauseAreAllSentAlthoughTheScreenComesLate(
    _ drafts: Drafts, _ secondsLate: Double
  ) async throws {
    try await talk(draft: drafts.standing, setAside: drafts.setAside, secondsLate: secondsLate) {
      (claude, channel) async throws in
      let texts = ["one", "two", "three", "four"]
      for text in texts { #expect(try await channel.say(text) == "typedAndReturned") }
      #expect(try await arrived(texts, at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      #expect(try await isKept(drafts.standing + drafts.setAside, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: one)
  func messagesWithoutAPauseAreAllSentInAFullScreen(_ drafts: Drafts) async throws {
    try await talk(draft: drafts.standing, setAside: drafts.setAside, layout: .fullscreen) {
      (claude, channel) async throws in
      let texts = ["one", "two", "three"]
      for text in texts { #expect(try await channel.say(text) == "typedAndReturned") }
      #expect(try await arrived(texts, at: claude), "\(claude.messages)")
      #expect(try await isKept(drafts.standing + drafts.setAside, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["a thought", "!: x1\n: x2"])
  func aLetterTypedAtTheMacRightBeforeTheFirstKeyLosesNoDraft(_ setAside: String) async throws {
    try await talk(setAside: setAside, at: [TalkingClaude.beforeTheKeys: .getsALetterAtTheMac]) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(try await areUntouched(Drafts(standing: "x", setAside: setAside), by: claude), "\(claude.prompt)")
      #expect(claude.typed == ".,\u{7F}\u{7F}", "both marks are taken back: \(claude.typed.debugDescription)")
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: ["x", "é", "..", "!.", fortyRows + "."], ["first", "!: first"])
  func onlyALoneMarkIsTakenForOneLeftBehind(_ standing: String, _ setAside: String) async throws {
    let drafts = Drafts(standing: standing, setAside: setAside)
    try await talk(draft: standing, setAside: setAside) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(try await areUntouched(drafts, by: claude), "\(claude.prompt) \(claude.setAside)")
      #expect(claude.typed.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["a thought", "!: x1 and more", "one\ntwo", "a, b, c", "x\u{0600}"])
  func aDraftWithTheCursorInsideItJoinsNoMessageAndIsKept(_ draft: String) async throws {
    try await talk(draft: draft, lettersBehindTheCursor: draft.utf8.count > 5 ? 4 : 0) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
      #expect(try await isKept(draft, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func theFirstKeyOfAMessageIsAMarkAloneAndNotTheLastOneAnyDeviceTyped() async throws {
    try await talk { (claude, first) async throws in
      let second = try await SayChannel.open(claude.host, as: try claude.host.addDevice(name: "Second"))
      #expect(try await first.say("a") == "typedAndReturned")
      #expect(try await second.say("b") == "typedAndReturned")
      #expect(try await first.say("c.") == "typedAndReturned")
      #expect(try await first.say("d") == "typedAndReturned")
      #expect(try await arrived(["a", "b", "c.", "d"], at: claude), "\(claude.messages)")
      let keys = zip([".", ",", ";", ","], ["a", "b", "c.", "d"]).map { "\($0)\u{7F}\u{1B}[200~ \($1) \u{1B}[201~\r" }
      #expect(claude.typed == keys.joined())
      second.stream.stop()
    }
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [TalkingClaude.Event.getsALetterInFrontAtTheMac, .getsShellModeAtTheMac],
    [2, 4])
  func noReturnIsPressedWhenMoreThanTheMessageStandsThere(_ event: TalkingClaude.Event, _ piece: Int) async throws {
    try await talk(at: [piece: event]) { (claude, channel) async throws in
      #expect(try await channel.say("first words\n2\n3\n4\n5\n6\n7\n8\n9") == "standsInPrompt promptDiffers")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty && !claude.typed.contains("\r"))
      #expect(claude.typed.components(separatedBy: "\u{1B}[200~").count - 1 == piece)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["!", "!     ", "!\n"], ["", "a thought"])
  func aLeftoverShellSignWithNothingBehindItIsNoDraft(_ standing: String, _ setAside: String) async throws {
    try await talk(draft: standing, setAside: setAside) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages) \(claude.commands)")
      #expect(claude.commands.isEmpty)
      #expect(try await isKept(setAside, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  nonisolated private static let whiteSpace = ["\n\n", "\n", "   ", "  \n  "]

  @Test(.timeLimit(.minutes(2)), arguments: whiteSpace, ["first", "!: first"])
  func whiteSpaceInThePromptOverADraftSetAsideIsRefusedAsWhiteSpace(
    _ standing: String, _ setAside: String
  ) async throws {
    let drafts = Drafts(standing: standing, setAside: setAside)
    try await talk(draft: standing, setAside: setAside) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped whiteSpace")
      #expect(try await areUntouched(drafts, by: claude), "\(claude.prompt.debugDescription) \(claude.setAside)")
      #expect(claude.typed.isEmpty, "\(claude.typed.debugDescription)")
      #expect(!claude.typed.contains("\u{13}"))
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: whiteSpace)
  func whiteSpaceAloneInThePromptIsKeptAndNothingIsTyped(_ standing: String) async throws {
    try await talk(draft: standing) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped whiteSpace")
      #expect(try await areUntouched(Drafts(standing: standing), by: claude), "\(claude.prompt.debugDescription)")
      #expect(claude.typed.isEmpty, "\(claude.typed.debugDescription)")
      #expect(!claude.typed.contains("\u{13}"))
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func spacesTypedAtTheMacRightBeforeTheFirstKeyAreKeptAndNothingIsTyped() async throws {
    try await talk(at: [TalkingClaude.beforeTheKeys: .getsSpacesAtTheMac]) { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped whiteSpace")
      #expect(try await areUntouched(Drafts(standing: "   "), by: claude), "\(claude.prompt.debugDescription)")
      #expect(claude.typed == ".\u{7F}", "the mark is taken back: \(claude.typed.debugDescription)")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["first", "!: first"])
  func spacesTypedAtTheMacRightBeforeTheFirstKeyOverADraftSetAsideAreRefusedAsWhiteSpace(
    _ setAside: String
  ) async throws {
    try await talk(setAside: setAside, at: [TalkingClaude.beforeTheKeys: .getsSpacesAtTheMac]) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped whiteSpace")
      #expect(try await areUntouched(Drafts(standing: "   ", setAside: setAside), by: claude), "\(claude.prompt)")
      #expect(claude.typed == ".\u{7F}", "the mark is taken back: \(claude.typed.debugDescription)")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.normal, .fullscreen], ["first", "!: first"])
  func emptyRowsTallerThanTheScreenOverADraftSetAsideAreKeptAndNothingIsTyped(
    _ layout: TalkingClaude.Layout, _ setAside: String
  ) async throws {
    let drafts = Drafts(standing: Self.fortyRows, setAside: setAside)
    try await talk(draft: drafts.standing, setAside: drafts.setAside, layout: layout) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(try await areUntouched(drafts, by: claude), "\(claude.prompt.debugDescription) \(claude.setAside)")
      #expect(claude.typed.isEmpty, "\(claude.typed.debugDescription)")
      #expect(claude.messages.isEmpty && claude.commands.isEmpty)
    }
  }
}
