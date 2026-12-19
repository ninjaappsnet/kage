import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// A terminal alone in a window with a hardware keyboard. Its clock stands still, so a key that waits for a text that
/// never comes waits for ever.
@MainActor
final class KeyboardedTerminal {
  let typing = TypedInto()
  private let window: ShownWindow

  init(layout: String) async throws {
    window = try ShownWindow(Color.clear)
    window.window.addSubview(typing.view)
    window.window.makeKeyAndVisible()
    KeyPresses.use(layout: layout)
    try await waitForLayout(writing: layout == "German" ? "z" : "y")
    try #require(typing.view.becomeFirstResponder())
  }

  private func waitForLayout(writing text: String) async throws {
    let watch = KeyPressWatch.on(window.window)
    while watch.textOfLast != text {
      let presses = watch.presses
      try press(.keyboardY)
      try #require(await becomes { watch.presses > presses })
      try #require(presses < 100, "the layout doesn't change")
    }
  }

  nonisolated deinit {}

  func press(_ key: KeyPresses.Key, holding modifiers: [KeyPresses.Key] = []) throws {
    try KeyPresses.press(key, holding: modifiers, in: window.window)
  }

  func becomes(_ condition: () -> Bool) async -> Bool { await window.becomes(condition) }

  private func forgetKeys() {
    typing.view.isTypingOn = false
    typing.view.isTypingOn = true
    typing.view.becomeFirstResponder()
  }

  /// Presses the key, and an arrow after it, which comes once nothing before it waits any more. Nil when it never does.
  /// An accent that waits for its letter takes the arrow instead.
  func inputs(for key: KeyPresses.Key, holding modifiers: [KeyPresses.Key] = []) async throws -> [TypingInput]? {
    let before = typing.inputs.count
    try press(key, holding: modifiers)
    try press(.down)
    let arrives = await becomes {
      !typing.view.composed.isEmpty || typing.inputs.count > before && typing.inputs.last.map(Self.isArrow) == true
    }
    if !arrives || !typing.view.composed.isEmpty { forgetKeys() }
    return arrives ? Array(typing.inputs[before...].dropLast()) : nil
  }

  private static func isArrow(_ input: TypingInput) -> Bool {
    if case .key(let key) = input { key.code == .down } else { false }
  }
}

/// What the Mac sends for a key, made by scripts/mac-keys.sh.
struct MacKeys {
  struct Key {
    var usage: KeyPresses.Key
    var held: String
    var sent: [String]

    /// Its accent waits for the next key.
    var isDead: Bool { sent.allSatisfy(\.isEmpty) }

    /// What the app sends where that isn't the Mac's. Without the Kitty keyboard protocol: xterm's byte for Ctrl-I,
    /// Ctrl-M and Ctrl-[, which Ghostty tells from Tab, Return and Esc unasked, and Ctrl-§, for which the Mac's U.S.
    /// layout has a "0". Keypad Enter with Shift, where the Kitty keyboard protocol reports alternate keys, has none:
    /// the Mac's alternate "3" is the ETX macOS writes for it.
    func expected(modes: [String]) -> [String] {
      let others = [
        "\\u{1b}[105;5u": "\\u{9}", "\\u{1b}[109;5u": "\\u{d}", "\\u{1b}[91;5u": "\\u{1b}",
        "\\u{1b}[167;5u": "\\u{1b}[167;5u",
      ]
      return zip(modes, sent).map { modes, sent in
        guard !modes.contains("[=") else {
          return usage == .keypadEnter ? sent.replacing("57414:3;", with: "57414;") : sent
        }
        return others[self.sent[1]] ?? sent
      }
    }
  }

  var modes: [String]
  var keys: [Key]

  init(layout: String) throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Support/mac-keys.tsv")
    let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
      $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    }
    modes = try #require(rows.first).dropFirst(3).map {
      ["legacy": "", "keypad": "\u{1B}=\u{1B}[?1035l"][$0] ?? "\u{1B}[\($0)u"
    }
    keys = try rows.filter { $0[0] == layout }.map {
      let usage = try #require(Int($0[1], radix: 16).flatMap(KeyPresses.Key.init(rawValue:)))
      return Key(usage: usage, held: $0[2], sent: Array($0[3...]))
    }
  }

  static func readable(_ bytes: Data) -> String {
    (String(bytes: bytes, encoding: .utf8) ?? "not UTF-8").unicodeScalars.map {
      $0.value < 0x20 || $0.value == 0x7F ? "\\u{\(String($0.value, radix: 16))}" : String($0)
    }.joined()
  }
}

extension TypingInputTests {
  private static let held: [(String, [KeyPresses.Key])] = [
    ("plain", []), ("shift", [.shift]), ("option", [.option]), ("ctrl", [.control]),
  ]
  private static let heldTogether: [(String, [KeyPresses.Key])] = [
    ("option-shift", [.option, .shift]), ("ctrl-shift", [.control, .shift]), ("ctrl-option", [.control, .option]),
  ]

  @MainActor
  private static func differences(
    on terminal: KeyboardedTerminal, from mac: MacKeys, holding held: [(String, [KeyPresses.Key])],
    where included: (MacKeys.Key) -> Bool
  ) async throws -> [String] {
    let screens = mac.modes.map(Self.screen)
    var different: [String] = []
    for (name, modifiers) in held {
      for key in mac.keys where key.held == name && !key.isDead && included(key) {
        let inputs = try await terminal.inputs(for: key.usage, holding: modifiers)
        let sent = screens.map { screen in
          inputs.map { MacKeys.readable($0.map(screen.bytes).reduce(Data(), +)) } ?? "never"
        }
        guard sent != key.expected(modes: mac.modes) else { continue }
        different.append("\(String(key.usage.rawValue, radix: 16)) \(name): \(sent), the Mac \(key.sent)")
      }
    }
    return different
  }

  private static func isPinnedByItsOwnTest(_ key: MacKeys.Key, on layout: String) -> Bool {
    layout == "US" && key.usage == .keyboardNonUSBackslash && key.held == "ctrl-option"
  }

  @Test(.timeLimit(.minutes(5)), arguments: ["US", "German"]) @MainActor
  func noKeyWaitsForATextThatNeverComes(layout: String) async throws {
    let terminal = try await KeyboardedTerminal(layout: layout)
    var waiting: [String] = []
    for usage in (0x04...0xDD).compactMap(KeyPresses.Key.init(rawValue:)) {
      for (name, modifiers) in Self.held where try await terminal.inputs(for: usage, holding: modifiers) == nil {
        waiting.append("\(String(usage.rawValue, radix: 16)) \(name)")
      }
    }
    #expect(waiting.isEmpty, "\(waiting.count) keys: \(waiting.joined(separator: ", "))")
  }

  @Test(.timeLimit(.minutes(10)), arguments: ["US", "German"]) @MainActor
  func aKeyThatWritesSendsWhatTheMacSends(layout: String) async throws {
    let terminal = try await KeyboardedTerminal(layout: layout)
    let mac = try MacKeys(layout: layout)
    let different = try await Self.differences(on: terminal, from: mac, holding: Self.held + Self.heldTogether) {
      !Self.isPinnedByItsOwnTest($0, on: layout)
    }
    #expect(different.isEmpty, "\(different.count) of \(mac.keys.count) keys:\n\(different.joined(separator: "\n"))")
  }

  @Test(.timeLimit(.minutes(2))) @MainActor
  func theKeysOnlyISOKeyboardsHaveSendWhatTheMacSendsBeforeShiftAloneWasPressedWithThem() async throws {
    let terminal = try await KeyboardedTerminal(layout: "US")
    let mac = try MacKeys(layout: "US")
    let isoKeys: [KeyPresses.Key] = [.keyboardNonUSPound, .keyboardNonUSBackslash]
    let different = try await Self.differences(on: terminal, from: mac, holding: Self.heldTogether) {
      isoKeys.contains($0.usage) && !Self.isPinnedByItsOwnTest($0, on: "US")
    }
    #expect(different.isEmpty, "\(different.count) keys:\n\(different.joined(separator: "\n"))")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func controlWithOptionOnTheSectionKeyIsWrongOnTheUSLayout() async throws {
    let terminal = try await KeyboardedTerminal(layout: "US")
    let mac = try MacKeys(layout: "US")
    let key = try #require(mac.keys.first { Self.isPinnedByItsOwnTest($0, on: "US") })
    let inputs = try await terminal.inputs(for: key.usage, holding: [.control, .option])
    let sent = mac.modes.map(Self.screen).map { screen in
      inputs.map { MacKeys.readable($0.map(screen.bytes).reduce(Data(), +)) } ?? "never"
    }
    withKnownIssue(
      """
      The Mac's U.S. layout writes 0 for Control with §, and with Option as Alt that is what goes. UIKit gives what \
      the layout writes with Control and Option together: Control's 0 on the U.S. layout, but Option's character \
      on others (\u{201E} for the German ^), so what Control alone writes isn't known and the key itself goes
      """
    ) {
      #expect(sent == key.sent)
    }
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func controlOnADeadKeyIsWrongOnTheGermanLayout() async throws {
    let terminal = try await KeyboardedTerminal(layout: "German")
    let mac = try MacKeys(layout: "German")
    for (name, modifiers) in [("ctrl", [KeyPresses.Key.control]), ("ctrl-option", [.control, .option])] {
      let key = try #require(mac.keys.first { $0.usage == .keyboardNonUSBackslash && $0.held == name })
      try #require(key.isDead)
      let inputs = try await terminal.inputs(for: key.usage, holding: modifiers)
      withKnownIssue(
        """
        On the Mac Control with the German ^ starts the accent and sends nothing. UIKit gives Control's \u{1E} for \
        it, and says that the key is an accent only when it is pressed alone
        """
      ) {
        #expect(inputs == [])
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false]) @MainActor
  func returnAfterADeadKeyComesAfterItsAccent(atOnce: Bool) async throws {
    let terminal = try await KeyboardedTerminal(layout: "German")
    try terminal.press(.keyboardEqualSign)
    if !atOnce { try #require(await terminal.becomes { terminal.typing.view.composed == "\u{B4}" }) }
    try terminal.press(.enter)
    #expect(await terminal.becomes { terminal.typing.inputs.last == .key(TerminalKey(.enter)) })
    #expect(terminal.typing.inputs == [.key(.typed("\u{B4}")), .key(TerminalKey(.enter))])
    #expect(terminal.typing.view.composed.isEmpty)
    try terminal.press(.one)
    #expect(
      await terminal.becomes { terminal.typing.inputs.last == .key(TerminalKey(.character("1"), position: .keyboard1)) }
    )
    #expect(terminal.typing.inputs.count == 3)
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func optionWithShiftSendsWhatShiftAloneWritesOnTheLayoutInUse() async throws {
    let terminal = try await KeyboardedTerminal(layout: "German")
    let screen = Self.screen("")
    let sent = { (inputs: [TypingInput]?) in inputs.map { MacKeys.readable($0.map(screen.bytes).reduce(Data(), +)) } }
    #expect(sent(try await terminal.inputs(for: .keyboard7, holding: [.shift])) == "/")
    #expect(sent(try await terminal.inputs(for: .keyboard7, holding: [.option, .shift])) == "\\u{1b}/")
    #expect(sent(try await terminal.inputs(for: .keyboard7, holding: [.control, .shift])) == "\\u{1f}")
    KeyPresses.use(layout: "US")
    var tries = 0
    while try await sent(terminal.inputs(for: .keyboardY)) != "y" {
      tries += 1
      try #require(tries < 100, "the layout doesn't change")
    }
    #expect(sent(try await terminal.inputs(for: .keyboard7, holding: [.option, .shift])) == "\\u{1b}&")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func optionWithShiftOnAKeyNotPressedWithShiftAloneYetIsWrongOnOtherLayouts() async throws {
    let terminal = try await KeyboardedTerminal(layout: "German")
    let screen = Self.screen("")
    let sent = try await terminal.inputs(for: .keyboard7, holding: [.option, .shift])
    withKnownIssue("UIKit doesn't say what Shift alone writes; the U.S. layout's shifted 7 stands in") {
      #expect(sent.map { MacKeys.readable($0.map(screen.bytes).reduce(Data(), +)) } == "\\u{1b}/")
    }
  }

  @Test @MainActor
  func capsLockGoesWithTheKeyToProgramsThatAskForEveryKey() {
    let typing = TypedInto()
    let key = HardwareKey(usage: .keyboardA, unmodified: "a", characters: "A", modifiers: .alphaShift)
    #expect(!typing.view.pressed(key))
    typing.view.insertText("A")
    let sent = ["", "\u{1B}[=9u"].map { modes in typing.inputs.map(Self.screen(modes).bytes) }
    #expect(sent == [[Data("A".utf8)], [Data("\u{1B}[97;65u".utf8)]])
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func aDeadKeyIsWaitedFor() async throws {
    let terminal = try await KeyboardedTerminal(layout: "German")
    let acute = KeyPresses.Key.keyboardEqualSign
    for key in [acute, .keyboardE, .enter, acute, .space, .enter, .one, .enter] { try terminal.press(key) }
    let enter = TypingInput.key(TerminalKey(.enter))
    let typed = [
      .key(.typed("\u{E9}")), enter, .key(.typed("\u{B4}")), enter,
      .key(TerminalKey(.character("1"), position: .keyboard1)), enter,
    ]
    #expect(await terminal.becomes { terminal.typing.inputs.count == typed.count })
    #expect(terminal.typing.inputs == typed)
  }
}
