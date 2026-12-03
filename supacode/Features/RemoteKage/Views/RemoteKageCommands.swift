import Sharing
import SupacodeSettingsShared
import SwiftUI

private struct RemoteAttachToggleActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  /// Attach the shown remote tab, or detach it when attached (`RemoteKageAttachToggle`).
  var remoteAttachToggleAction: FocusedAction<Void>? {
    get { self[RemoteAttachToggleActionKey.self] }
    set { self[RemoteAttachToggleActionKey.self] = newValue }
  }
}

/// The menu item behind ⇧⌘A. It lives in the menu so the chord works while an
/// attached terminal has the keyboard: Ghostty unbinds every terminal-reachable
/// `AppShortcuts` chord, so the key falls through to the menu.
struct RemoteKageCommands: Commands {
  @FocusedValue(\.remoteAttachToggleAction) private var attachToggleAction
  @Shared(.settingsFile) private var settingsFile

  var body: some Commands {
    let shortcut = AppShortcuts.attachRemoteTab.effective(from: settingsFile.global.shortcutOverrides)
    CommandGroup(after: .newItem) {
      Button("Attach or Detach Remote Tab") {
        attachToggleAction?()
      }
      .appKeyboardShortcut(shortcut)
      .help(AppShortcut.helpText("Attach the shown remote tab, or detach it when attached", shortcut: shortcut))
      .disabled(attachToggleAction?.isEnabled != true)
    }
  }
}
