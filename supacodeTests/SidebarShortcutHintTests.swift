import Carbon.HIToolbox
import Foundation
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SidebarShortcutHintTests {
  private let hostID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!

  private func display(_ slot: Int, _ overrides: [AppShortcutID: AppShortcutOverride] = [:]) -> String {
    AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: slot, overrides: overrides)!
  }

  @Test func numberedLocalRowsShowTheirShortcutWithoutAnyKeyHeld() {
    let first = WorktreeID("/l/1")
    let second = WorktreeID("/l/2")
    let beyond = WorktreeID("/l/99")

    let hints = SidebarShortcutHints.local(
      slotByID: [first: 0, second: 1, beyond: 40], hasRemoteHosts: false, isThisMacExpanded: true, overrides: [:])

    #expect(hints == [first: display(0), second: display(1)])
  }

  @Test func aCollapsedThisMacShowsNoLocalHints() {
    let hints = SidebarShortcutHints.local(
      slotByID: [WorktreeID("/l/1"): 0], hasRemoteHosts: true, isThisMacExpanded: false, overrides: [:])
    #expect(hints.isEmpty)
  }

  @Test func numberedRemoteRowsShowTheirShortcut() {
    let row = RemoteKageSelection(hostID: hostID, worktreeID: "w")
    #expect(SidebarShortcutHints.remote(slots: [row: 2], overrides: [:]) == [row: display(2)])
  }

  @Test func holdingControlBrightensTheDefaultHintsAndCommandDoesNot() {
    let all = Set((0..<AppShortcuts.worktreeSelection.count).map { display($0) })
    #expect(SidebarShortcutHints.emphasized(held: .control, overrides: [:]) == all)
    #expect(SidebarShortcutHints.emphasized(held: .command, overrides: [:]).isEmpty)
    #expect(SidebarShortcutHints.emphasized(held: [.control, .shift], overrides: [:]).isEmpty)
    #expect(SidebarShortcutHints.emphasized(held: [], overrides: [:]).isEmpty)
  }

  @Test func anOverriddenShortcutBrightensWithItsOwnModifiers() {
    let overrides: [AppShortcutID: AppShortcutOverride] = [
      .selectWorktree(1): AppShortcutOverride(keyCode: UInt16(kVK_ANSI_1), modifiers: .option)
    ]
    let optionHint = display(0, overrides)

    #expect(SidebarShortcutHints.emphasized(held: .option, overrides: overrides) == [optionHint])
    #expect(!SidebarShortcutHints.emphasized(held: .control, overrides: overrides).contains(optionHint))
  }
}
