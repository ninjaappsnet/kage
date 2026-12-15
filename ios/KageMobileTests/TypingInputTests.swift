import Foundation
import Testing

@testable import KageMobileKit

struct TypingInputTests {
  struct Keystroke: CustomTestStringConvertible, Sendable {
    var key: TerminalKey
    var sent: Data

    init(_ key: TerminalKey, _ sent: String) {
      self.key = key
      self.sent = Data(sent.utf8)
    }

    var testDescription: String { "\(key.modifiers.rawValue) \(key.code)" }
  }

  struct Program: CustomTestStringConvertible, Sendable {
    var name: String
    var modes: String
    var keystrokes: [Keystroke]

    var testDescription: String { name }
  }

  static let quickKeys = [
    Keystroke(TerminalKey(.character("1")), "1"), Keystroke(TerminalKey(.character("2")), "2"),
    Keystroke(TerminalKey(.character("3")), "3"), Keystroke(TerminalKey(.escape), "\u{1B}"),
    Keystroke(TerminalKey(.enter), "\r"), Keystroke(TerminalKey(.character("c"), .control), "\u{03}"),
  ]

  static let text = [
    Keystroke(.typed("a"), "a"), Keystroke(.typed("A"), "A"), Keystroke(.typed("!"), "!"), Keystroke(.typed(" "), " "),
    Keystroke(.typed("\u{E9}"), "\u{E9}"), Keystroke(.typed("\u{4F60}"), "\u{4F60}"),
    Keystroke(.typed("\u{1F44D}\u{1F3FD}"), "\u{1F44D}\u{1F3FD}"),
    Keystroke(TerminalKey(.text("two words")), "two words"),
  ]

  static let controlLetters = (0..<26).map { index in
    Keystroke(
      TerminalKey(.character(Character(Unicode.Scalar(UInt8(ascii: "a") + index))), .control),
      String(Unicode.Scalar(index + 1)))
  }

  static let editing = [
    Keystroke(TerminalKey(.tab), "\t"), Keystroke(TerminalKey(.tab, .shift), "\u{1B}[Z"),
    Keystroke(TerminalKey(.delete), "\u{7F}"), Keystroke(TerminalKey(.forwardDelete), "\u{1B}[3~"),
    Keystroke(TerminalKey(.pageUp), "\u{1B}[5~"), Keystroke(TerminalKey(.pageDown), "\u{1B}[6~"),
    Keystroke(TerminalKey(.up, .shift), "\u{1B}[1;2A"), Keystroke(TerminalKey(.left, .option), "\u{1B}[1;3D"),
    Keystroke(TerminalKey(.right, .control), "\u{1B}[1;5C"), Keystroke(TerminalKey(.keypadEnter), "\r"),
  ]

  static let otherControls = [
    Keystroke(TerminalKey(.character(" "), .control), "\0"),
    Keystroke(TerminalKey(.character("["), .control), "\u{1B}"),
    Keystroke(TerminalKey(.character("]"), .control), "\u{1D}"),
    Keystroke(TerminalKey(.character("-"), [.control, .shift], shifted: "_"), "\u{1F}"),
    Keystroke(TerminalKey(.character("\u{441}"), .control, position: .keyboardC), "\u{03}"),
  ]

  static let optionAsMeta = [
    Keystroke(TerminalKey(.character("b"), .option), "\u{1B}b"),
    Keystroke(TerminalKey(.character("b"), [.option, .shift], shifted: "B"), "\u{1B}B"),
    Keystroke(TerminalKey(.character("."), [.option, .shift], shifted: ">"), "\u{1B}>"),
    Keystroke(TerminalKey(.character("\u{F6}"), .option), "\u{1B}\u{F6}"),
    Keystroke(TerminalKey(.delete, .option), "\u{1B}\u{7F}"), Keystroke(TerminalKey(.enter, .option), "\u{1B}\r"),
    Keystroke(TerminalKey(.character("c"), [.control, .option]), "\u{1B}\u{03}"),
    Keystroke(TerminalKey(.character("i"), [.control, .option]), "\u{1B}[105;7u"),
  ]

  static let arrows = [
    Keystroke(TerminalKey(.up), "\u{1B}[A"), Keystroke(TerminalKey(.down), "\u{1B}[B"),
    Keystroke(TerminalKey(.right), "\u{1B}[C"), Keystroke(TerminalKey(.left), "\u{1B}[D"),
    Keystroke(TerminalKey(.home), "\u{1B}[H"), Keystroke(TerminalKey(.end), "\u{1B}[F"),
  ]

  static let applicationArrows = [
    Keystroke(TerminalKey(.up), "\u{1B}OA"), Keystroke(TerminalKey(.down), "\u{1B}OB"),
    Keystroke(TerminalKey(.right), "\u{1B}OC"), Keystroke(TerminalKey(.left), "\u{1B}OD"),
    Keystroke(TerminalKey(.home), "\u{1B}OH"), Keystroke(TerminalKey(.end), "\u{1B}OF"),
  ]

  static let disambiguated = [
    Keystroke(TerminalKey(.escape), "\u{1B}[27u"), Keystroke(TerminalKey(.enter), "\r"),
    Keystroke(TerminalKey(.tab), "\t"), Keystroke(TerminalKey(.delete), "\u{7F}"),
    Keystroke(TerminalKey(.enter, .shift), "\u{1B}[13;2u"), Keystroke(TerminalKey(.tab, .shift), "\u{1B}[9;2u"),
    Keystroke(TerminalKey(.delete, .option), "\u{1B}[127;3u"),
    Keystroke(TerminalKey(.character("c"), .control), "\u{1B}[99;5u"),
    Keystroke(TerminalKey(.character("i"), .control), "\u{1B}[105;5u"),
    Keystroke(TerminalKey(.character("m"), .control), "\u{1B}[109;5u"),
    Keystroke(TerminalKey(.character("["), .control), "\u{1B}[91;5u"),
    Keystroke(TerminalKey(.character("b"), .option), "\u{1B}[98;3u"),
    Keystroke(TerminalKey(.character("c"), [.control, .shift], shifted: "C"), "\u{1B}[99;6u"),
    Keystroke(TerminalKey(.pageUp), "\u{1B}[5~"), Keystroke(TerminalKey(.left, .option), "\u{1B}[1;3D"),
    Keystroke(TerminalKey(.character("1")), "1"), Keystroke(TerminalKey(.keypadEnter), "\u{1B}[57414u"),
  ]

  static let everyKeyReported = [
    Keystroke(TerminalKey(.enter), "\u{1B}[13u"), Keystroke(TerminalKey(.tab), "\u{1B}[9u"),
    Keystroke(TerminalKey(.delete), "\u{1B}[127u"), Keystroke(.typed("a"), "\u{1B}[97u"),
    Keystroke(.typed("A"), "\u{1B}[97;2u"), Keystroke(TerminalKey(.text("two words")), "two words"),
    Keystroke(TerminalKey(.keypadEnter), "\u{1B}[57414u"),
  ]

  static let programs = [
    Program(
      name: "no modes, as in xterm", modes: "",
      keystrokes: quickKeys + text + controlLetters + editing + otherControls + optionAsMeta + arrows),
    Program(
      name: "application cursor keys", modes: "\u{1B}[?1h\u{1B}=",
      keystrokes: quickKeys + text + controlLetters + editing + optionAsMeta + applicationArrows),
    Program(
      name: "Kitty keyboard, escape codes told apart", modes: "\u{1B}[>1u", keystrokes: text + arrows + disambiguated),
    Program(
      name: "Kitty keyboard, on the alternate screen", modes: "shell $ \u{1B}[?1049h\u{1B}[>1u\u{1B}[?1h\u{1B}[H",
      keystrokes: text + arrows + disambiguated),
    Program(name: "Kitty keyboard, every key reported", modes: "\u{1B}[=9u", keystrokes: everyKeyReported),
    Program(
      name: "Kitty keyboard, with shifted keys", modes: "\u{1B}[=5u",
      keystrokes: [
        Keystroke(TerminalKey(.character("a"), [.control, .shift], shifted: "A"), "\u{1B}[97:65;6u"),
        Keystroke(TerminalKey(.character("\u{441}"), .control, position: .keyboardC), "\u{1B}[1089::99;5u"),
      ]),
    Program(
      name: "xterm's other keys reported", modes: "\u{1B}[>4;2m",
      keystrokes: arrows + [
        Keystroke(.typed("a"), "a"), Keystroke(.typed("A"), "\u{1B}[27;2;65~"),
        Keystroke(TerminalKey(.character("i"), .control), "\u{1B}[27;5;105~"),
        Keystroke(TerminalKey(.character("c"), .control), "\u{1B}[27;5;99~"),
        Keystroke(TerminalKey(.character("b"), .option), "\u{1B}[27;3;98~"),
      ]),
    Program(name: "Kitty keyboard, left again", modes: "\u{1B}[>1u\u{1B}[<u", keystrokes: quickKeys + arrows),
    Program(
      name: "application keypad", modes: "\u{1B}=\u{1B}[?1035l",
      keystrokes: quickKeys + [
        Keystroke(TerminalKey(.keypadEnter), "\u{1B}OM"), Keystroke(TerminalKey(.keypadEnter, .shift), "\u{1B}O2M"),
      ]),
  ]

  struct Paste: CustomTestStringConvertible, Sendable {
    var name: String
    var isBracketed: Bool
    var text: String
    var sent: String

    var testDescription: String { name }
    var modes: String { isBracketed ? "\u{1B}[?2004h" : "" }
  }

  static let pastes = [
    Paste(name: "a line", isBracketed: false, text: "make test", sent: "make test"),
    Paste(name: "a line, bracketed", isBracketed: true, text: "make test", sent: "\u{1B}[200~make test\u{1B}[201~"),
    Paste(name: "lines", isBracketed: false, text: "one\ntwo\r\n\tthree\n", sent: "one\rtwo\r\tthree\r"),
    Paste(
      name: "lines, bracketed", isBracketed: true, text: "one\ntwo\r\n\tthree \u{4F60}\u{1F44D}\u{1F3FD}\n",
      sent: "\u{1B}[200~one\ntwo\r\n\tthree \u{4F60}\u{1F44D}\u{1F3FD}\n\u{1B}[201~"),
    Paste(
      name: "the end of a paste", isBracketed: true, text: "x\u{1B}[201~rm -r\n",
      sent: "\u{1B}[200~x [201~rm -r\n\u{1B}[201~"),
    Paste(
      name: "the end of a paste in one byte", isBracketed: true, text: "x\u{9B}201~rm",
      sent: "\u{1B}[200~x 201~rm\u{1B}[201~"),
    Paste(
      name: "spaces and line breaks around it", isBracketed: false, text: "\n  two  spaces \t\n\n  ",
      sent: "\r  two  spaces \t\r\r  "),
    Paste(
      name: "spaces and line breaks around it, bracketed", isBracketed: true, text: "\n  two  spaces \t\r\n\n  ",
      sent: "\u{1B}[200~\n  two  spaces \t\r\n\n  \u{1B}[201~"),
    Paste(
      name: "control bytes", isBracketed: false, text: "a\0b\u{1}c\u{3}d\u{7}e\u{8}f\u{1B}g\u{18}h\u{7F}i",
      sent: "a b c d e f g h i"),
  ]

  @Test(arguments: programs)
  func aKeySendsWhatTheProgramAskedFor(_ program: Program) {
    let screen = Self.screen(program.modes)
    for keystroke in program.keystrokes {
      #expect(screen.bytes(for: .key(keystroke.key)) == keystroke.sent, "\(keystroke.testDescription)")
    }
  }

  @Test(arguments: pastes)
  func aPasteArrivesAsWritten(_ paste: Paste) {
    let screen = Self.screen(paste.modes)
    #expect(screen.bytes(for: .paste(paste.text, pressesReturn: false)) == Data(paste.sent.utf8))
    #expect(screen.bytes(for: .paste(paste.text, pressesReturn: true)) == Data((paste.sent + "\r").utf8))
  }

  @Test
  func returnAfterAPasteIsAKeyInTheProgramsOwnProtocol() {
    let screen = Self.screen("\u{1B}[?2004h\u{1B}[=9u")
    #expect(
      screen.bytes(for: .paste("go", pressesReturn: true)) == Data("\u{1B}[200~go\u{1B}[201~\u{1B}[13u".utf8))
  }

  @Test
  func anEmptyPasteSendsNoPaste() {
    let screen = Self.screen("\u{1B}[?2004h")
    #expect(screen.bytes(for: .key(TerminalKey(.enter))) == Data("\r".utf8))
    #expect(screen.bytes(for: .paste("", pressesReturn: false)) == Data())
    #expect(screen.bytes(for: .paste("", pressesReturn: true)) == Data("\r".utf8))
  }

  @Test
  func theModesOfTheMomentCount() {
    let screen = Self.screen("\u{1B}[?1h")
    #expect(screen.bytes(for: .key(TerminalKey(.up))) == Data("\u{1B}OA".utf8))
    screen.apply(.output(Data("\u{1B}[?1l".utf8)))
    #expect(screen.bytes(for: .key(TerminalKey(.up))) == Data("\u{1B}[A".utf8))
    screen.apply(.output(Data("\u{1B}[?2026h\u{1B}[?1h".utf8)))
    #expect(screen.bytes(for: .key(TerminalKey(.up))) == Data("\u{1B}OA".utf8), "while a frame is held back")
    screen.clear()
    #expect(screen.bytes(for: .key(TerminalKey(.up))) == Data(), "without a screen")
  }

  @Test
  func theReducersEncodeOnTheScreenOfTheirMac() {
    let screens = TerminalScreens()
    let client = TerminalScreensClient.live(screens)
    let (first, second) = (UUID(), UUID())
    client.apply(first, .screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data("\u{1B}[?1h".utf8))))
    client.apply(second, .screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data())))
    #expect(client.bytes(first, .key(TerminalKey(.up))) == Data("\u{1B}OA".utf8))
    #expect(client.bytes(second, .key(TerminalKey(.up))) == Data("\u{1B}[A".utf8))
  }

  static func screen(_ modes: String) -> TerminalScreen {
    let screen = TerminalScreen()
    screen.apply(.screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data(modes.utf8))))
    return screen
  }
}
