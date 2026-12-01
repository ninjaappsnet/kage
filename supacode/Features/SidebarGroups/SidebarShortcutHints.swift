import SupacodeSettingsShared
import SwiftUI

/// The worktree shortcut each numbered sidebar row shows. Always visible;
/// brighter while exactly that shortcut's modifier keys are held.
enum SidebarShortcutHints {
  static func local(
    slotByID: [Worktree.ID: Int],
    hasRemoteHosts: Bool,
    isThisMacExpanded: Bool,
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> [Worktree.ID: String] {
    guard !hasRemoteHosts || isThisMacExpanded else { return [:] }
    return slotByID.compactMapValues { AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: $0, overrides: overrides) }
  }

  static func remote(
    slots: [RemoteKageSelection: Int],
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> [RemoteKageSelection: String] {
    slots.compactMapValues { AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: $0, overrides: overrides) }
  }

  /// The hints to show bright while `held` are down: those whose shortcut
  /// needs exactly these modifiers.
  static func emphasized(
    held: EventModifiers,
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> Set<String> {
    let relevant: EventModifiers = [.command, .control, .option, .shift]
    let pressed = held.intersection(relevant)
    guard !pressed.isEmpty else { return [] }
    var hints: Set<String> = []
    for shortcut in AppShortcuts.worktreeSelection {
      guard let effective = shortcut.effective(from: overrides),
        effective.modifiers.intersection(relevant) == pressed,
        let display = AppShortcut.display(of: effective)
      else { continue }
      hints.insert(display)
    }
    return hints
  }
}
