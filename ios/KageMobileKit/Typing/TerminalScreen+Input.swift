import GhosttyVt
import UIKit

extension TerminalScreen {
  /// What the input sends to the session, the way the program on screen asked for keys and pastes. Empty without a
  /// screen.
  func bytes(for input: TypingInput) -> Data { withEngine { $0.bytes(for: input) } ?? Data() }
}

extension TerminalEngine {
  fileprivate func bytes(for input: TypingInput) -> Data {
    switch input {
    case .key(let key): encode(key)
    case .paste(let text, let pressesReturn): encode(text) + (pressesReturn ? encode(TerminalKey(.enter)) : Data())
    }
  }

  private func encode(_ text: String) -> Data {
    guard !text.isEmpty else { return Data() }
    var bracketedPaste = GhosttyTerminalModeConfig(mode: ghostty_mode_new(2004, false), value: false)
    ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &bracketedPaste)
    let lines = bracketedPaste.value ? text : text.replacing("\r\n", with: "\n")
    var bytes = Self.withoutControls(lines).utf8.map(CChar.init(bitPattern:))
    return Self.output { output, capacity, length in
      ghostty_paste_encode(&bytes, bytes.count, bracketedPaste.value, output, capacity, &length)
    }
  }

  private static func withoutControls(_ text: String) -> String {
    String(
      String.UnicodeScalarView(
        text.unicodeScalars.map { scalar in
          let isControl = scalar.properties.generalCategory == .control && !"\t\n\r".unicodeScalars.contains(scalar)
          return isControl ? " " : scalar
        }))
  }

  private func encode(_ key: TerminalKey) -> Data {
    let sent = ghosttyEncoding(key)
    if let unshifted = key.withoutItsShiftedText, sent == Data([0x1B] + key.text.utf8) {
      return ghosttyEncoding(unshifted)
    }
    guard let twin = key.keyWithTheSameByte, isCSIu(sent), !usesKittyKeyboard else { return sent }
    return ghosttyEncoding(twin)
  }

  private var usesKittyKeyboard: Bool {
    var flags: GhosttyKittyKeyFlags = 0
    ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, &flags)
    return flags != 0
  }

  private func isCSIu(_ sent: Data) -> Bool { sent.last == UInt8(ascii: "u") && sent.starts(with: [0x1B, 0x5B]) }

  private func ghosttyEncoding(_ key: TerminalKey) -> Data {
    var encoder: GhosttyKeyEncoder?
    var event: GhosttyKeyEvent?
    ghostty_key_encoder_new(nil, &encoder)
    ghostty_key_event_new(nil, &event)
    defer {
      ghostty_key_event_free(event)
      ghostty_key_encoder_free(encoder)
    }
    guard let encoder, let event else { return Data() }
    ghostty_key_encoder_setopt_from_terminal(encoder, terminal)
    var optionAsAlt = GHOSTTY_OPTION_AS_ALT_TRUE
    ghostty_key_encoder_setopt(encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &optionAsAlt)
    ghostty_key_event_set_action(event, GHOSTTY_KEY_ACTION_PRESS)
    ghostty_key_event_set_key(event, key.ghosttyKey)
    ghostty_key_event_set_mods(event, key.modifiers.ghosttyMods)
    let text = key.text.utf8.map(CChar.init(bitPattern:))
    if !text.isEmpty {
      ghostty_key_event_set_consumed_mods(event, GhosttyMods(GHOSTTY_MODS_SHIFT | GHOSTTY_MODS_CAPS_LOCK))
    }
    if let codepoint = key.unshiftedCodepoint { ghostty_key_event_set_unshifted_codepoint(event, codepoint) }
    return text.withUnsafeBufferPointer { text in
      ghostty_key_event_set_utf8(event, text.baseAddress, text.count)
      return Self.output { output, capacity, length in
        ghostty_key_encoder_encode(encoder, event, output, capacity, &length)
      }
    }
  }

  private static func output(
    _ encode: (UnsafeMutablePointer<CChar>?, Int, inout Int) -> GhosttyResult
  ) -> Data {
    var length = 0
    guard encode(nil, 0, &length) == GHOSTTY_OUT_OF_SPACE else { return Data() }
    var output = [CChar](repeating: 0, count: length)
    guard encode(&output, output.count, &length) == GHOSTTY_SUCCESS else { return Data() }
    return Data(output.prefix(length).map(UInt8.init(bitPattern:)))
  }
}

extension TerminalKey {
  /// Xterm sends one byte for Tab and Ctrl-I, Return and Ctrl-M, Esc and Ctrl-[. Ghostty tells them apart with CSI u
  /// even when the program asked for nothing. With Shift or Option as well, Ghostty's own sequence goes, as on the Mac.
  fileprivate var keyWithTheSameByte: TerminalKey? {
    let twins: [Character: Code] = ["i": .tab, "m": .enter, "[": .escape]
    guard case .character(let character) = code, modifiers.contains(.control),
      modifiers.isDisjoint(with: [.shift, .option]),
      let twin = twins[character]
    else { return nil }
    return TerminalKey(twin, modifiers.subtracting(.control))
  }

  /// Ghostty on the Mac sends ESC and the key's unshifted character for Option with a shifted character outside
  /// ASCII, where Option is Alt.
  fileprivate var withoutItsShiftedText: TerminalKey? {
    guard modifiers.contains(.option), let shifted, shifted.utf8.count > 1 else { return nil }
    var key = self
    key.shifted = nil
    return key
  }

  fileprivate var text: String {
    switch code {
    case .text(let text): text
    case .character(let character): String(shifted ?? character)
    default: ""
    }
  }

  fileprivate var unshiftedCodepoint: UInt32? {
    guard case .character(let character) = code, character.unicodeScalars.count == 1 else { return nil }
    return character.unicodeScalars.first?.value
  }

  fileprivate var ghosttyKey: GhosttyKey {
    switch code {
    case .enter: GHOSTTY_KEY_ENTER
    case .keypadEnter: GHOSTTY_KEY_NUMPAD_ENTER
    case .tab: GHOSTTY_KEY_TAB
    case .escape: GHOSTTY_KEY_ESCAPE
    case .delete: GHOSTTY_KEY_BACKSPACE
    case .forwardDelete: GHOSTTY_KEY_DELETE
    case .up: GHOSTTY_KEY_ARROW_UP
    case .down: GHOSTTY_KEY_ARROW_DOWN
    case .left: GHOSTTY_KEY_ARROW_LEFT
    case .right: GHOSTTY_KEY_ARROW_RIGHT
    case .home: GHOSTTY_KEY_HOME
    case .end: GHOSTTY_KEY_END
    case .pageUp: GHOSTTY_KEY_PAGE_UP
    case .pageDown: GHOSTTY_KEY_PAGE_DOWN
    case .character(let character):
      (position ?? USKeyboard.keys[character]).flatMap { Self.writingKeys[$0] } ?? GHOSTTY_KEY_UNIDENTIFIED
    case .text: GHOSTTY_KEY_UNIDENTIFIED
    }
  }

  private static let writingKeys: [UIKeyboardHIDUsage: GhosttyKey] = {
    let keys: [UIKeyboardHIDUsage: GhosttyKey] = [
      .keyboard0: GHOSTTY_KEY_DIGIT_0, .keyboardSpacebar: GHOSTTY_KEY_SPACE, .keyboardHyphen: GHOSTTY_KEY_MINUS,
      .keyboardEqualSign: GHOSTTY_KEY_EQUAL, .keyboardOpenBracket: GHOSTTY_KEY_BRACKET_LEFT,
      .keyboardCloseBracket: GHOSTTY_KEY_BRACKET_RIGHT, .keyboardBackslash: GHOSTTY_KEY_BACKSLASH,
      .keyboardNonUSPound: GHOSTTY_KEY_BACKSLASH, .keyboardSemicolon: GHOSTTY_KEY_SEMICOLON,
      .keyboardQuote: GHOSTTY_KEY_QUOTE, .keyboardGraveAccentAndTilde: GHOSTTY_KEY_BACKQUOTE,
      .keyboardComma: GHOSTTY_KEY_COMMA, .keyboardPeriod: GHOSTTY_KEY_PERIOD, .keyboardSlash: GHOSTTY_KEY_SLASH,
      .keyboardNonUSBackslash: GHOSTTY_KEY_INTL_BACKSLASH, .keypadSlash: GHOSTTY_KEY_NUMPAD_DIVIDE,
      .keypadAsterisk: GHOSTTY_KEY_NUMPAD_MULTIPLY, .keypadHyphen: GHOSTTY_KEY_NUMPAD_SUBTRACT,
      .keypadPlus: GHOSTTY_KEY_NUMPAD_ADD, .keypad0: GHOSTTY_KEY_NUMPAD_0, .keypadPeriod: GHOSTTY_KEY_NUMPAD_DECIMAL,
      .keypadEqualSign: GHOSTTY_KEY_NUMPAD_EQUAL,
    ]
    return keys.merging(row(of: 26, from: .keyboardA, GHOSTTY_KEY_A)) { $1 }
      .merging(row(of: 9, from: .keyboard1, GHOSTTY_KEY_DIGIT_1)) { $1 }
      .merging(row(of: 9, from: .keypad1, GHOSTTY_KEY_NUMPAD_1)) { $1 }
  }()

  private static func row(
    of count: Int, from first: UIKeyboardHIDUsage, _ key: GhosttyKey
  ) -> [(UIKeyboardHIDUsage, GhosttyKey)] {
    zip(USKeyboard.usages(from: first), key.rawValue...).prefix(count).map { ($0, GhosttyKey(rawValue: $1)) }
  }
}

extension TerminalKey.Modifiers {
  fileprivate var ghosttyMods: GhosttyMods {
    let mods = [
      (Self.shift, GHOSTTY_MODS_SHIFT), (.control, GHOSTTY_MODS_CTRL), (.option, GHOSTTY_MODS_ALT),
      (.capsLock, GHOSTTY_MODS_CAPS_LOCK),
    ]
    return GhosttyMods(mods.filter { contains($0.0) }.map(\.1).reduce(0, |))
  }
}
