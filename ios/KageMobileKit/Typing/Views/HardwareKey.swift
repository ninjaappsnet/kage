import UIKit

/// A key press on a hardware keyboard.
struct HardwareKey: Equatable {
  var usage: UIKeyboardHIDUsage
  /// What the key writes without modifiers.
  var unmodified: String
  /// What it writes with them. Empty for a dead key, whose accent waits for the next key.
  var characters: String
  var modifiers: UIKeyModifierFlags
  var shifted: String?
}

extension HardwareKey {
  init(_ key: UIKey) {
    self.init(
      usage: key.keyCode, unmodified: key.charactersIgnoringModifiers, characters: key.characters,
      modifiers: key.modifierFlags)
  }

  /// What the text system writes for it, or shows as an accent to be completed. Nil when it writes nothing: UIKit names
  /// the function keys in words and others by control characters.
  var text: String? {
    guard !modifiers.contains(.command) else { return nil }
    switch usage {
    case .keyboardReturnOrEnter, .keypadEnter: return "\n"
    case .keyboardTab: return "\t"
    default: break
    }
    let text = characters.isEmpty ? unmodified : characters
    return Self.isWritten(text) ? text : nil
  }

  /// UIKit gives what Option makes the key write, or with Control a control character, but never what Shift alone
  /// makes it write: that is known only from an earlier press with Shift alone.
  var writtenWithShift: Character? {
    [modifiers.contains(.alternate) ? nil : characters, shifted].lazy.compactMap { $0 }
      .first { $0.count == 1 && Self.isWritten($0) }?.first
  }

  static func isWritten(_ text: String) -> Bool {
    !text.isEmpty && !text.hasPrefix("UIKeyInput")
      && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
  }

  var repeats: Bool {
    usage != .keyboardCapsLock
      && !(UIKeyboardHIDUsage.keyboardLeftControl.rawValue...UIKeyboardHIDUsage.keyboardRightGUI.rawValue)
        .contains(usage.rawValue)
  }
}

extension TerminalKey {
  /// Nil for what the text system types and for keys with Command.
  init?(_ key: HardwareKey) {
    guard !key.modifiers.contains(.command) else { return nil }
    let modifiers = Modifiers(key.modifiers)
    if let code = Self.codes[key.usage] ?? (key.unmodified == UIKeyCommand.inputEscape ? .escape : nil) {
      self.init(code, modifiers)
      return
    }
    guard HardwareKey.isWritten(key.unmodified), key.unmodified.count == 1, let character = key.unmodified.first,
      !modifiers.isDisjoint(with: [.control, .option])
    else { return nil }
    self.init(
      .character(character), modifiers,
      shifted: modifiers.contains(.shift) ? Self.shifted(character, key) : nil,
      position: key.usage)
  }

  /// The key that has written the text. Nil when the text is an input method's, or an accent's with its letter.
  init?(_ key: HardwareKey, writing text: String) {
    guard key.characters == text, HardwareKey.isWritten(text), !key.modifiers.contains(.command), text.count == 1,
      key.unmodified.count == 1,
      let character = key.unmodified.first
    else { return nil }
    self.init(
      .character(character), Modifiers(key.modifiers), shifted: text == key.unmodified ? nil : text.first,
      position: key.usage)
  }

  private static let codes: [UIKeyboardHIDUsage: Code] = [
    .keyboardReturnOrEnter: .enter, .keypadEnter: .keypadEnter, .keyboardTab: .tab, .keyboardEscape: .escape,
    .keyboardDeleteOrBackspace: .delete, .keyboardDeleteForward: .forwardDelete, .keyboardUpArrow: .up,
    .keyboardDownArrow: .down, .keyboardLeftArrow: .left, .keyboardRightArrow: .right, .keyboardHome: .home,
    .keyboardEnd: .end, .keyboardPageUp: .pageUp, .keyboardPageDown: .pageDown,
  ]

  private static let shiftedPunctuation = Dictionary(
    uniqueKeysWithValues: zip("1234567890-=[]\\;'`,./§", "!@#$%^&*()_+{}|:\"~<>?±"))

  private static func usCharacter(of usage: UIKeyboardHIDUsage) -> Character? {
    USKeyboard.characters[usage] ?? USKeyboard.isoCharacters[usage]
  }

  private static func shifted(_ character: Character, _ key: HardwareKey) -> Character? {
    let uppercase = character.uppercased()
    let shifted =
      key.writtenWithShift ?? (character == Self.usCharacter(of: key.usage) ? shiftedPunctuation[character] : nil)
      ?? (uppercase.count == 1 ? uppercase.first : nil)
    return shifted == character ? nil : shifted
  }
}

extension TerminalKey.Modifiers {
  init(_ flags: UIKeyModifierFlags) {
    let held: [(UIKeyModifierFlags, Self)] = [
      (.shift, .shift), (.control, .control), (.alternate, .option), (.alphaShift, .capsLock),
    ]
    self.init(held.filter { flags.contains($0.0) }.map(\.1))
  }
}
