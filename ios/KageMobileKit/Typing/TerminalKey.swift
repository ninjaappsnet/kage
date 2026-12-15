import UIKit

/// One key press, or text that came without one, as a terminal's keyboard makes it.
struct TerminalKey: Equatable, Sendable {
  enum Code: Hashable, Sendable {
    case enter
    case keypadEnter
    case tab
    case escape
    case delete
    case forwardDelete
    case up
    case down
    case left
    case right
    case home
    case end
    case pageUp
    case pageDown
    /// A key that writes, named by what it writes without modifiers.
    case character(Character)
    case text(String)
  }

  struct Modifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let shift = Modifiers(rawValue: 1 << 0)
    static let control = Modifiers(rawValue: 1 << 1)
    static let option = Modifiers(rawValue: 1 << 2)
    static let capsLock = Modifiers(rawValue: 1 << 3)
  }

  var code: Code
  var modifiers: Modifiers
  /// What the key writes with Shift or Caps Lock.
  var shifted: Character?
  /// The key itself, whatever the layout has it write. Ctrl goes by it when the layout has no Latin letters.
  var position: UIKeyboardHIDUsage?

  init(_ code: Code, _ modifiers: Modifiers = [], shifted: Character? = nil, position: UIKeyboardHIDUsage? = nil) {
    self.code = code
    self.modifiers = modifiers
    self.shifted = shifted
    self.position = position
  }

  /// The key that writes this character, as far as the character tells.
  static func typed(_ character: Character) -> TerminalKey {
    let lowercase = character.lowercased()
    guard lowercase.count == 1, let key = lowercase.first, key != character else {
      return TerminalKey(.character(character))
    }
    return TerminalKey(.character(key), .shift, shifted: character)
  }
}
