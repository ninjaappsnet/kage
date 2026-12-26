import SwiftUI

extension View {
  /// For a card's own field: while it has the keyboard on a phone on its side, the message box gives its room to it.
  func takesTheMessageBoxesRoom(whileTyping isTyping: Bool) -> some View {
    modifier(TakesTheMessageBoxesRoom(isTyping: isTyping))
  }

  /// For what gives way to a field: takes no room, no tap and no key, and VoiceOver doesn't find it. It stays in its
  /// window, so it keeps what it holds and still tells what covers it.
  func away(_ isAway: Bool) -> some View {
    frame(height: isAway ? 0 : nil, alignment: .top)
      .opacity(isAway ? 0 : 1)
      .disabled(isAway)
      .accessibilityHidden(isAway)
  }
}

/// The own field of a card is typed in where the message box has no room beside it.
struct CardFieldNeedsTheRoom: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct TakesTheMessageBoxesRoom: ViewModifier {
  let isTyping: Bool

  @Environment(\.verticalSizeClass) private var height

  func body(content: Content) -> some View {
    content.preference(key: CardFieldNeedsTheRoom.self, value: isTyping && height == .compact)
  }
}
