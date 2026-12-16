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
  @State private var lockedTaps = 0

  var body: some View {
    screen()
      .overlay {
        TerminalTypingSurface(isUnlocked: content.lock == .unlocked, keyboard: keyboard, actions: lookingActions)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .environment(\.terminalTaps, taps)
      .onChange(of: content.lock, initial: true) { taps.tapped = screenTapped }
      .accessibilityAction(named: content.lock == .unlocked ? "Type Into Session" : "Show How to Type", screenTapped)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        TypingBar(content: content, draft: $draft, actions: lookingActions, keyboard: keyboard, lockedTaps: lockedTaps)
      }
  }

  /// Looks whether the session is covered before anything is sent to it.
  private var lookingActions: TypingActions {
    var looking = actions
    looking.input = { [keyboard, input = actions.input] typed in
      keyboard.look()
      return input(typed)
    }
    return looking
  }

  private func screenTapped() {
    if content.lock == .unlocked { keyboard.typeIntoTerminal() } else { lockedTaps += 1 }
  }
}

/// Where typing goes: the terminal, the compose bar, or nowhere.
@MainActor
final class TypingKeyboard {
  weak var terminal: TerminalTypingView?
  weak var composeBar: UITextView?
  var coverChanged: (Bool) -> Void = { _ in }
  private var isCovered: Bool?
  private weak var setAside: UIView?
  private var isJustUnlocked = false
  private let hasHardwareKeyboard: () -> Bool

  init(hasHardwareKeyboard: @escaping () -> Bool = { GCKeyboard.coalesced != nil }) {
    self.hasHardwareKeyboard = hasHardwareKeyboard
  }

  nonisolated deinit {}

  /// A hardware keyboard types into the terminal from here on, without a tap: typing was unlocked, or another tab was
  /// opened while it is.
  /// iOS reports no keyboard the first time an app asks, so this waits until there is one.
  func unlocked() { isJustUnlocked = true }

  func typeIntoTerminal() { terminal?.becomeFirstResponder() }

  /// Tells when something covers the terminal, and leaves the hardware keyboard to it while it does. UIKit sends keys
  /// to the first responder, also when that is under a sheet.
  func look() {
    guard let terminal, terminal.window != nil else { return }
    let covered = Presentations.cover(terminal)
    if covered { setKeyboardAside() }
    if covered != isCovered {
      isCovered = covered
      coverChanged(covered)
      if !covered { takeKeyboardBack() }
    }
    if !covered { takeKeyboardAfterUnlock() }
  }

  private func takeKeyboardAfterUnlock() {
    guard isJustUnlocked, hasHardwareKeyboard() else { return }
    isJustUnlocked = false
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
  let isUnlocked: Bool
  let keyboard: TypingKeyboard
  let actions: TypingActions

  func makeUIView(context: Context) -> TerminalTypingView { TerminalTypingView() }

  static func dismantleUIView(_ view: TerminalTypingView, coordinator: ()) { view.isUnlocked = false }

  func updateUIView(_ view: TerminalTypingView, context: Context) {
    view.input = actions.input
    view.mainLoopPassed = { [keyboard] in keyboard.look() }
    keyboard.coverChanged = actions.coverChanged
    keyboard.terminal = view
    guard view.isUnlocked != isUnlocked else { return }
    view.isUnlocked = isUnlocked
    if isUnlocked { keyboard.unlocked() }
  }
}
