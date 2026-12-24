import Foundation
import Testing

@testable import KageMobileKit

extension TypingSizeTests {
  struct Modes: CustomTestStringConvertible {
    var testDescription: String
    var set: String
  }

  nonisolated static let modes = [
    Modes(testDescription: "a shell", set: ""),
    Modes(testDescription: "bracketed paste", set: "\u{1B}[?2004h"),
    Modes(testDescription: "bracketed paste and Claude Code's keys", set: "\u{1B}[?2004h\u{1B}[=1u"),
    Modes(testDescription: "every key with its text", set: "\u{1B}[?2004h\u{1B}[=31u"),
  ]

  nonisolated static let longest = [
    ("letters", "a"), ("lines", "line\n"), ("Windows lines", "a\r\nbc"), ("control bytes", "\u{1}\u{1B}[201~"),
    ("emoji", "\u{1F44D}"),
  ].map { name, piece in
    LongText(name, String(repeating: piece, count: DeviceTypingLimit.longestText / piece.utf8.count))
  }

  @Test(arguments: modes, longest)
  func twoOfTheLongestTextsAreSentInLessThanZmxHolds(_ modes: Modes, _ long: LongText) throws {
    let text = long.text
    let screen = TypingInputTests.screen(modes.set)
    let room = try InputZmxHolds.size()
    let pasted = screen.bytes(for: .paste(text, pressesReturn: true))
    #expect(pasted.count >= text.utf8.count - text.count { $0 == "\r\n" })
    #expect(2 * pasted.count < room, "\(pasted.count) bytes for a paste")
    let written = try #require(TypingInput.typed(text))
    let typed = screen.bytes(for: written) + screen.bytes(for: .key(TerminalKey(.enter)))
    #expect(typed.count > text.utf8.count / 2)
    #expect(2 * typed.count < room, "\(typed.count) bytes for a text the keyboard wrote")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func aTextAtTheLimitArrivesWhole(isBracketed: Bool) async throws {
    let line = "0123456789 abcdefghijklmnopqrstuvwxyz 0123456789 "
    let text = String(String(repeating: line, count: 2_100).prefix(DeviceTypingLimit.longestText))
    let session = try await LiveSession(writing: [Data((isBracketed ? "\u{1B}[?2004h" : "ready").utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await PairedPhone.paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.isReadyToType())
    #expect(phone.controls.input(.paste(text, pressesReturn: true)))
    let sent = Data((isBracketed ? "\u{1B}[200~\(text)\u{1B}[201~\r" : text + "\r").utf8)
    #expect(await session.hasReceived(sent, within: 30))
    #expect(!phone.controls.input(.paste(text + "!", pressesReturn: true)))
    await phone.leave()
    #expect(try await session.end().input == sent)
  }
}
