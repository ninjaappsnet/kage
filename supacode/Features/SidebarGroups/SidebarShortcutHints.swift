import SupacodeSettingsShared
import SwiftUI

/// The worktree shortcut each numbered sidebar row shows. Always visible;
/// brighter while exactly that shortcut's modifier keys are held.
enum SidebarShortcutHints {
  static func local(
    structure: SidebarStructure,
    hasRemoteHosts: Bool,
    isThisMacExpanded: Bool,
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> (hints: [Worktree.ID: String], slotCount: Int) {
    let slotIDs = SidebarHotkeyTargets.localSlotIDs(
      structure, hasRemoteHosts: hasRemoteHosts, isThisMacExpanded: isThisMacExpanded)
    return (local(slotIDs: slotIDs, overrides: overrides), slotIDs.count)
  }

  static func local(
    slotIDs: [Worktree.ID],
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> [Worktree.ID: String] {
    var hints: [Worktree.ID: String] = [:]
    for (slot, id) in slotIDs.enumerated() {
      hints[id] = AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: slot, overrides: overrides)
    }
    return hints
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
