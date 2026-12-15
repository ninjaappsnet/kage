import Carbon
import Foundation
import GhosttyVt

/// What Ghostty on the Mac sends for every key that writes, from the Mac's keyboard layouts and Ghostty's own encoder,
/// put together as in GhosttySurfaceView. Option is Meta, as with `macos-option-as-alt = true`.
struct Layout {
  let name: String
  private let data: Data

  init(_ name: String) {
    let wanted = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
    guard let sources = TISCreateInputSourceList(wanted, true)?.takeRetainedValue() as? [TISInputSource],
      let source = sources.first, let found = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { fatalError("no keyboard layout \(name)") }
    self.name = name
    data = Unmanaged<CFData>.fromOpaque(found).takeUnretainedValue() as Data
  }

  /// Empty for a dead key, unless its accent is wanted alone.
  func writes(_ keyCode: UInt16, with modifiers: Int, accentsAlone: Bool = false) -> String {
    var (dead, length) = (UInt32(0), 0)
    var characters = [UniChar](repeating: 0, count: 8)
    let isoKeyboard: UInt32 = 41
    data.withUnsafeBytes { bytes in
      _ = UCKeyTranslate(
        bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, keyCode, UInt16(kUCKeyActionDown),
        UInt32(modifiers >> 8), isoKeyboard, accentsAlone ? OptionBits(kUCKeyTranslateNoDeadKeysMask) : 0,
        &dead, characters.count, &length, &characters)
    }
    return String(utf16CodeUnits: characters, count: length)
  }
}

struct Held {
  var name: String
  var carbon: Int
  var ghostty: Int32

  static let sets = [
    Held(name: "plain", carbon: 0, ghostty: 0), Held(name: "shift", carbon: shiftKey, ghostty: GHOSTTY_MODS_SHIFT),
    Held(name: "option", carbon: 0, ghostty: GHOSTTY_MODS_ALT),
    Held(name: "ctrl", carbon: controlKey, ghostty: GHOSTTY_MODS_CTRL),
    Held(name: "option-shift", carbon: shiftKey, ghostty: GHOSTTY_MODS_ALT | GHOSTTY_MODS_SHIFT),
    Held(name: "ctrl-shift", carbon: controlKey | shiftKey, ghostty: GHOSTTY_MODS_CTRL | GHOSTTY_MODS_SHIFT),
    Held(name: "ctrl-option", carbon: controlKey, ghostty: GHOSTTY_MODS_CTRL | GHOSTTY_MODS_ALT),
  ]
}

struct Key {
  /// The key's number on the USB HID keyboard page.
  var usage: Int
  var keyCode: UInt16
  var ghostty: GhosttyKey

  static let all: [Key] = {
    let letters: [UInt16] = [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
    ]
    let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    let numpad: [UInt16] = [83, 84, 85, 86, 87, 88, 89, 91, 92]
    let others = [
      Key(usage: 0x27, keyCode: 29, ghostty: GHOSTTY_KEY_DIGIT_0),
      Key(usage: 0x2C, keyCode: 49, ghostty: GHOSTTY_KEY_SPACE),
      Key(usage: 0x2D, keyCode: 27, ghostty: GHOSTTY_KEY_MINUS),
      Key(usage: 0x2E, keyCode: 24, ghostty: GHOSTTY_KEY_EQUAL),
      Key(usage: 0x2F, keyCode: 33, ghostty: GHOSTTY_KEY_BRACKET_LEFT),
      Key(usage: 0x30, keyCode: 30, ghostty: GHOSTTY_KEY_BRACKET_RIGHT),
      Key(usage: 0x31, keyCode: 42, ghostty: GHOSTTY_KEY_BACKSLASH),
      Key(usage: 0x32, keyCode: 42, ghostty: GHOSTTY_KEY_BACKSLASH),
      Key(usage: 0x33, keyCode: 41, ghostty: GHOSTTY_KEY_SEMICOLON),
      Key(usage: 0x34, keyCode: 39, ghostty: GHOSTTY_KEY_QUOTE),
      Key(usage: 0x35, keyCode: 50, ghostty: GHOSTTY_KEY_BACKQUOTE),
      Key(usage: 0x36, keyCode: 43, ghostty: GHOSTTY_KEY_COMMA),
      Key(usage: 0x37, keyCode: 47, ghostty: GHOSTTY_KEY_PERIOD),
      Key(usage: 0x38, keyCode: 44, ghostty: GHOSTTY_KEY_SLASH),
      Key(usage: 0x54, keyCode: 75, ghostty: GHOSTTY_KEY_NUMPAD_DIVIDE),
      Key(usage: 0x55, keyCode: 67, ghostty: GHOSTTY_KEY_NUMPAD_MULTIPLY),
      Key(usage: 0x56, keyCode: 78, ghostty: GHOSTTY_KEY_NUMPAD_SUBTRACT),
      Key(usage: 0x57, keyCode: 69, ghostty: GHOSTTY_KEY_NUMPAD_ADD),
      Key(usage: 0x58, keyCode: 76, ghostty: GHOSTTY_KEY_NUMPAD_ENTER),
      Key(usage: 0x62, keyCode: 82, ghostty: GHOSTTY_KEY_NUMPAD_0),
      Key(usage: 0x63, keyCode: 65, ghostty: GHOSTTY_KEY_NUMPAD_DECIMAL),
      Key(usage: 0x64, keyCode: 10, ghostty: GHOSTTY_KEY_INTL_BACKSLASH),
      Key(usage: 0x67, keyCode: 81, ghostty: GHOSTTY_KEY_NUMPAD_EQUAL),
    ]
    func row(_ usage: Int, _ keyCodes: [UInt16], _ first: GhosttyKey) -> [Key] {
      keyCodes.enumerated().map {
        Key(
          usage: usage + $0.offset, keyCode: $0.element,
          ghostty: GhosttyKey(first.rawValue + GhosttyKey.RawValue($0.offset)))
      }
    }
    let rows =
      row(0x04, letters, GHOSTTY_KEY_A) + row(0x1E, digits, GHOSTTY_KEY_DIGIT_1)
      + row(0x59, numpad, GHOSTTY_KEY_NUMPAD_1)
    return (rows + others).sorted { $0.usage < $1.usage }
  }()
}

extension Layout {
  func sends(_ key: Key, _ held: Held, to modes: String) -> String {
    let control: Unicode.Scalar = " "
    var text = writes(key.keyCode, with: held.carbon)
    if text.unicodeScalars.count == 1, text.unicodeScalars.first! < control {
      text = writes(key.keyCode, with: held.carbon & ~controlKey)
    }
    if text.isEmpty { return "" }
    var terminal: GhosttyTerminal?
    ghostty_terminal_new(nil, &terminal, 80, 24)
    var encoder: GhosttyKeyEncoder?
    var event: GhosttyKeyEvent?
    ghostty_key_encoder_new(nil, &encoder)
    ghostty_key_event_new(nil, &event)
    defer {
      ghostty_key_event_free(event)
      ghostty_key_encoder_free(encoder)
      ghostty_terminal_free(terminal)
    }
    Array(modes.utf8).withUnsafeBufferPointer { ghostty_terminal_vt_write(terminal, $0.baseAddress, $0.count) }
    ghostty_key_encoder_setopt_from_terminal(encoder, terminal)
    var optionAsAlt = GHOSTTY_OPTION_AS_ALT_TRUE
    ghostty_key_encoder_setopt(encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &optionAsAlt)
    ghostty_key_event_set_action(event, GHOSTTY_KEY_ACTION_PRESS)
    ghostty_key_event_set_key(event, key.ghostty)
    ghostty_key_event_set_mods(event, GhosttyMods(held.ghostty))
    ghostty_key_event_set_consumed_mods(event, GhosttyMods(held.ghostty & GHOSTTY_MODS_SHIFT))
    ghostty_key_event_set_unshifted_codepoint(
      event, writes(key.keyCode, with: 0, accentsAlone: true).unicodeScalars.first?.value ?? 0)
    var characters = text.utf8.map(CChar.init(bitPattern:))
    ghostty_key_event_set_utf8(event, &characters, characters.count)
    var (output, length) = ([CChar](repeating: 0, count: 128), 0)
    guard ghostty_key_encoder_encode(encoder, event, &output, output.count, &length) == GHOSTTY_SUCCESS else {
      fatalError("not encoded: \(key.usage) \(held.name)")
    }
    guard let sent = String(validating: output.prefix(length), as: UTF8.self) else {
      fatalError("not UTF-8: \(key.usage) \(held.name)")
    }
    return sent
  }
}

extension String {
  var readable: String {
    unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? "\\u{\(String($0.value, radix: 16))}" : String($0) }
      .joined()
  }
}

let modes = [("legacy", "")] + [1, 5, 9, 31].map { ("=\($0)", "\u{1B}[=\($0)u") } + [("keypad", "\u{1B}=\u{1B}[?1035l")]
print((["layout", "usage", "held"] + modes.map(\.0)).joined(separator: "\t"))
for layout in ["US", "German"].map(Layout.init) {
  for held in Held.sets {
    for key in Key.all {
      let keys = modes.map { layout.sends(key, held, to: $0.1).readable }
      print(([layout.name, String(key.usage, radix: 16), held.name] + keys).joined(separator: "\t"))
    }
  }
}
