/// Something the user made for the session on screen. What it sends depends on the terminal at that moment:
/// ``TerminalScreen/bytes(for:)``.
enum TypingInput: Equatable, Sendable {
  case paste(String, pressesReturn: Bool)
  case key(TerminalKey)
}

extension TypingInput {
  /// What the text system typed: a key where it was one.
  static func typed(_ text: String) -> TypingInput? {
    switch text {
    case "": return nil
    case "\n", "\r": return .key(TerminalKey(.enter))
    case "\t": return .key(TerminalKey(.tab))
    default: break
    }
    if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
      return .paste(text, pressesReturn: false)
    }
    if text.count == 1, let character = text.first { return .key(.typed(character)) }
    return .key(TerminalKey(.text(text)))
  }
}
