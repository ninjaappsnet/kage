import GameController
import SwiftUI
import UIKit

/// A session's screen that can be typed into, with the typing controls under it.
struct TypingSessionView<Screen: View>: View {
  let content: TypingContent
  @Binding var draft: String
  let actions: TypingActions
  @ViewBuilder let screen: () -> Screen

  @State var keyboard = TypingKeyboard()
  @State private var taps = TerminalTaps()
  @State private var tapsWhileOff = 0

  var body: some View {
    screen()
      .overlay {
        TerminalTypingSurface(isTypingOn: content.isOn, keyboard: keyboard, actions: lookingActions)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .environment(\.terminalTaps, taps)
      .onChange(of: content.isOn, initial: true) { taps.tapped = screenTapped }
      .accessibilityAction(named: content.isOn ? "Type Into Session" : "Show How to Type", screenTapped)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        BelowTheTerminal {
          TypingBar(
            content: content, draft: $draft, actions: lookingActions, keyboard: keyboard, tapsWhileOff: tapsWhileOff)
        }
      }
  }

  /// Looks whether the session is covered before anything is sent to it.
  private var lookingActions: TypingActions {
    var looking = actions
    looking.press = { [keyboard, press = actions.press] in
      let pressed = press()
      return TypingPress { input, isRepeat in
        keyboard.look()
        return pressed.write(input, isRepeat)
      }
    }
    return looking
  }

  private func screenTapped() {
    if content.isOn { keyboard.typeIntoTerminal() } else { tapsWhileOff += 1 }
  }
}

/// Where typing goes: the terminal, the compose bar, or nowhere.
@MainActor
final class TypingKeyboard {
  weak var terminal: TerminalTypingView?
  weak var composeBar: UITextView?
  var coverChanged: (Bool) -> Void = { _ in }
  private(set) var isCovered: Bool?
  private weak var setAside: UIView?
  private var isOffered = false
  private let hasHardwareKeyboard: () -> Bool

  init(hasHardwareKeyboard: @escaping () -> Bool = { GCKeyboard.coalesced != nil }) {
    self.hasHardwareKeyboard = hasHardwareKeyboard
  }

  nonisolated deinit {}

  /// A hardware keyboard types into the terminal from here on, without a tap: a tab was opened, or typing is on again.
  /// iOS reports no keyboard the first time an app asks, so this waits until there is one.
  func offerToTerminal() { isOffered = true }

  func typeIntoTerminal() { terminal?.becomeFirstResponder() }

  /// Tells when something covers the terminal, or the box of a chat, and leaves the hardware keyboard to it while it
  /// does. UIKit sends keys to the first responder, also when that is under a sheet.
  func look() {
    guard let shown: UIView = terminal ?? composeBar, shown.window != nil else { return }
    let covered = Presentations.cover(shown)
    if covered { setKeyboardAside() }
    if covered != isCovered {
      isCovered = covered
      coverChanged(covered)
      if !covered { takeKeyboardBack() }
    }
    if !covered { takeOfferedKeyboard() }
  }

  private func takeOfferedKeyboard() {
    guard isOffered, hasHardwareKeyboard() else { return }
    isOffered = false
    let isWriting = composeBar?.hasText == true || terminal?.window?.hasFocusedTextInput == true
    if !isWriting { typeIntoTerminal() }
  }

  private func setKeyboardAside() {
    guard hasHardwareKeyboard(),
      let typedInto = [terminal, composeBar].compactMap(\.self).first(where: \.isFirstResponder)
    else { return }
    setAside = typedInto
    typedInto.resignFirstResponder()
  }

  private func takeKeyboardBack() {
    if let setAside, setAside.window != nil { setAside.becomeFirstResponder() }
    setAside = nil
  }

  func putAway() {
    _ = terminal?.resignFirstResponder()
    composeBar?.resignFirstResponder()
  }
}

extension UIView {
  fileprivate var hasFocusedTextInput: Bool {
    isFirstResponder && self is any UITextInput || subviews.contains(where: \.hasFocusedTextInput)
  }
}

struct TerminalTypingSurface: UIViewRepresentable {
  let isTypingOn: Bool
  let keyboard: TypingKeyboard
  let actions: TypingActions

  func makeUIView(context: Context) -> TerminalTypingView {
    keyboard.offerToTerminal()
    return TerminalTypingView()
  }

  static func dismantleUIView(_ view: TerminalTypingView, coordinator: ()) { view.leave() }

  func updateUIView(_ view: TerminalTypingView, context: Context) {
    view.press = actions.press
    view.mainLoopPassed = { [keyboard] in keyboard.look() }
    keyboard.coverChanged = actions.coverChanged
    keyboard.terminal = view
    guard view.isTypingOn != isTypingOn else { return }
    view.isTypingOn = isTypingOn
    if isTypingOn { keyboard.offerToTerminal() }
  }
}
