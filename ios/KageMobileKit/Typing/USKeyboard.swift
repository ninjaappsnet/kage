import UIKit

enum USKeyboard {
  static let characters: [UIKeyboardHIDUsage: Character] = {
    let punctuation: [UIKeyboardHIDUsage: Character] = [
      .keyboardSpacebar: " ", .keyboardHyphen: "-", .keyboardEqualSign: "=", .keyboardOpenBracket: "[",
      .keyboardCloseBracket: "]", .keyboardBackslash: "\\", .keyboardSemicolon: ";", .keyboardQuote: "'",
      .keyboardGraveAccentAndTilde: "`", .keyboardComma: ",", .keyboardPeriod: ".", .keyboardSlash: "/",
    ]
    return punctuation.merging(zip(usages(from: .keyboardA), "abcdefghijklmnopqrstuvwxyz")) { $1 }
      .merging(zip(usages(from: .keyboard1), "1234567890")) { $1 }
  }()

  static let keys = Dictionary(uniqueKeysWithValues: characters.map { ($1, $0) })

  /// What the keys only ISO keyboards have write, the one beside Return and the one beside the left Shift.
  static let isoCharacters: [UIKeyboardHIDUsage: Character] = [.keyboardNonUSPound: "\\", .keyboardNonUSBackslash: "§"]

  static func usages(from first: UIKeyboardHIDUsage) -> some Sequence<UIKeyboardHIDUsage> {
    (first.rawValue...).lazy.compactMap(UIKeyboardHIDUsage.init(rawValue:))
  }
}
