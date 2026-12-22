import Foundation
import Testing

@testable import supacode

extension DeviceGateSayTests {
  private static func withAFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kage-marks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  private static func turn(of session: String = "supa-12", in folder: URL) throws -> DeviceSayTurn {
    let turn = DeviceSayTurn(session, in: folder)
    try #require(try turn.begin(by: .now, whileWaiting: {}))
    return turn
  }

  @Test func theLastMarkOutlivesTheGateThatKeptItAndIsOnlyItsSessions() throws {
    try Self.withAFolder { folder in
      var turn = try Self.turn(in: folder)
      #expect(turn.lastMark == .success(nil), "no mark was typed yet")
      for mark in SayMarks.all {
        #expect(turn.keep(mark))
        turn.end()
        turn = try Self.turn(in: folder)
        #expect(turn.lastMark == .success(mark))
      }
      #expect(try Self.turn(of: "supa-11", in: folder).lastMark == .success(nil), "a byte that was skipped")
      #expect(try Self.turn(of: "supa-13", in: folder).lastMark == .success(nil), "behind the end of the file")
    }
  }

  @Test(arguments: [UInt8(ascii: "x"), UInt8(ascii: " "), 1, 0x7F, 0xFF])
  func aByteThatIsNoMarkSaysNothing(_ byte: UInt8) throws {
    try Self.withAFolder { folder in
      try Data(repeating: byte, count: 1 << 12).write(to: folder.appending(path: "say.lock"))
      #expect(try Self.turn(in: folder).lastMark == .failure(.markUnknown))
    }
  }

  @Test func aMarkThatCannotBeReadOrKeptIsNotTakenForNone() throws {
    let turn = DeviceSayTurn("supa-12", in: FileManager.default.temporaryDirectory)
    #expect(turn.lastMark == .failure(.markUnknown))
    #expect(!turn.keep("."))
  }

  @Test(.timeLimit(.minutes(2)))
  func noKeyIsPressedWhenTheMacCannotTellWhichMarkWasTypedLast() async throws {
    try await talk { (claude, channel) async throws in
      let file = claude.host.paths.folder.appending(path: "say.lock")
      try Data(repeating: UInt8(ascii: "x"), count: 1 << 20).write(to: file)
      #expect(try await channel.say("hello") == "notTyped markUnknown")
      #expect(claude.typed.isEmpty)
      try Data().write(to: file)
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["hello", "a line\nand another one"])
  func noReturnIsPressedWhenTheBackspaceTookALetterTypedAtTheMacInsteadOfTheMark(_ text: String) async throws {
    try await talk(at: [TalkingClaude.beforeWrite(2): .getsALetterAtTheMac]) { (claude, channel) async throws in
      #expect(try await channel.say(text) == "standsInPrompt promptDiffers")
      #expect(claude.prompt == ". \(text) " && claude.messages.isEmpty && !claude.typed.contains("\r"))
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      ("a thought", "a tho.ught"), ("one\ntwo", "one.\ntwo"), ("!: x1 and more", "!: x1 and. more"),
    ], [0, 4])
  func aDraftIsWholeApartFromTheMarkWhenTheBackspaceTookALetterTypedAtTheMac(
    _ draft: (String, String), _ behindTheCursor: Int
  ) async throws {
    let event = [TalkingClaude.beforeWrite(2): TalkingClaude.Event.getsALetterAtTheMac]
    let inside = draft.0 == "a thought" ? 4 : draft.0 == "one\ntwo" ? 4 : 5
    try await talk(draft: draft.0, at: event, lettersBehindTheCursor: behindTheCursor == 0 ? 0 : inside) {
      (claude, channel) async throws in
      for text in ["hello", "and again"] { #expect(try await channel.say(text) == "typedAndReturned") }
      #expect(try await arrived(["hello", "and again"], at: claude), "\(claude.messages)")
      #expect(claude.commands.isEmpty)
      let kept = behindTheCursor == 0 ? draft.0 + "." : draft.1
      #expect(try await isKept(kept, by: claude), "\(claude.prompt) \(claude.setAside)")
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      (TalkingClaude.Event.getsAFileAtTheMac, "look at @/etc/hosts"), (.getsACommandAtTheMac, "/mod"),
    ], [TalkingClaude.Layout.normal, .fullscreen])
  func marksThatClosedAListAreTakenBackWhole(
    _ typed: (TalkingClaude.Event, String), _ layout: TalkingClaude.Layout
  ) async throws {
    try await talk(setAside: "a thought", at: [TalkingClaude.beforeTheKeys: typed.0], layout: layout) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(try await claude.host.eventually { claude.prompt == typed.1 && claude.setAside == "a thought" })
      #expect(claude.typed == ".,\u{7F}\u{7F}", "\(claude.typed.debugDescription)")
      #expect(try await channel.say("hello") == "notTyped promptUnreadable", "the list is open again")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["a thought", "one\ntwo", "!: x1 and more"], [0, 4])
  func aMarkInsideADraftIsTakenBackWhole(_ draft: String, _ behindTheCursor: Int) async throws {
    let event = [TalkingClaude.beforeTheKeys: TalkingClaude.Event.setsTheSameAsideAtTheMac]
    try await talk(draft: draft, at: event, lettersBehindTheCursor: behindTheCursor) {
      (claude, channel) async throws in
      #expect(try await channel.say("hello") == "notTyped twoDrafts")
      #expect(try await claude.host.eventually { claude.prompt == draft && claude.setAside == draft })
      #expect(claude.typed == ".\u{7F}", "\(claude.typed.debugDescription)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [TalkingClaude.Layout.normal, .fullscreen])
  func aMarkInTheGreyWordsOfClaudeIsTakenBackWhole(_ layout: TalkingClaude.Layout) async throws {
    try await talk(layout: layout, suggestion: "write a poem.") { (claude, channel) async throws in
      #expect(try await channel.say("hello") == "typedAndReturned")
      #expect(try await arrived(["hello"], at: claude), "\(claude.messages)")
      #expect(claude.typed == ".\u{7F}\u{1B}[200~ hello \u{1B}[201~\r", "\(claude.typed.debugDescription)")
      #expect(try await claude.host.eventually { claude.prompt.isEmpty && claude.setAside.isEmpty })
    }
  }
}
