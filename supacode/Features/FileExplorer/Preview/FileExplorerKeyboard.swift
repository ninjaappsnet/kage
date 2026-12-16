import SwiftUI

/// Keyboard focus and the keys of the explorer's tree. A chord stays with the
/// app's shortcuts.
struct FileExplorerKeyboard: ViewModifier {
  let browser: FileExplorerBrowser
  var isFocused: FocusState<Bool>.Binding

  private static let chords: EventModifiers = [.command, .option, .control, .shift]
  private static let keys: [KeyEquivalent: FileExplorerNavigation.Key] = [
    .upArrow: .up,
    .downArrow: .down,
    .leftArrow: .left,
    .rightArrow: .right,
    .return: .returnKey,
    .escape: .escape,
  ]

  func body(content: Content) -> some View {
    content
      .focusable()
      .focusEffectDisabled()
      .focused(isFocused)
      .onKeyPress(keys: Set(Self.keys.keys), phases: [.down, .repeat]) { press in
        guard press.modifiers.isDisjoint(with: Self.chords), let key = Self.keys[press.key] else { return .ignored }
        return browser.press(key) ? .handled : .ignored
      }
  }
}
