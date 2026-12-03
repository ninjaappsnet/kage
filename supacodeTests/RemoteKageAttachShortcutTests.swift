import AppKit
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

private struct ShortcutKey: CodingKey {
  var stringValue: String
  var intValue: Int? { nil }
  init(_ stringValue: String) { self.stringValue = stringValue }
  init?(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { nil }
}

/// ⌘⇧A (shift-command-A) attaches the shown remote tab, and detaches it when attached (R6).
@MainActor
struct RemoteKageAttachShortcutTests {
  private let available = RemoteKageAttachAvailability.available(zmxPath: "/zmx", session: "supa-1")

  @Test func itIsShiftCommandA() {
    #expect(AppShortcuts.attachRemoteTab.id == .attachRemoteTab)
    #expect(AppShortcuts.attachRemoteTab.keyEquivalent == KeyEquivalent("a"))
    #expect(AppShortcuts.attachRemoteTab.modifiers == [.command, .shift])
    #expect(AppShortcuts.attachRemoteTab.display == "⌘⇧A")
  }

  @Test func itIsListedInSettingsAndCustomizable() {
    #expect(AppShortcuts.all.contains { $0.id == .attachRemoteTab })
    #expect(AppShortcuts.attachRemoteTab.isCustomizable)
    #expect(AppShortcutID.attachRemoteTab.displayName == "Attach or Detach Remote Tab")
    #expect(AppShortcuts.conflictWarnings(from: [:])[.attachRemoteTab] == nil)
  }

  @Test func itsOverrideRoundTripsThroughTheSettingsFile() {
    let decoded = AppShortcutID(codingKey: ShortcutKey("attachRemoteTab"))
    #expect(decoded == .attachRemoteTab)
    #expect(decoded?.codingKey.stringValue == "attachRemoteTab")
  }

  @Test func theTerminalLetsItThroughToTheMenu() {
    #expect(AppShortcutID.attachRemoteTab.isReachableFromTerminal)
    #expect(AppShortcuts.attachRemoteTab.ghosttyUnbindConfigLine == "keybind = shift+super+a=unbind")
    #expect(AppShortcuts.ghosttyKeybindConfigLines(from: [:]).contains("keybind = shift+super+a=unbind"))
  }

  @Test func itAttachesADetachedTabAndDetachesAnAttachedOne() {
    #expect(RemoteKageAttachToggle.action(isAttached: false, availability: available) == .attach)
    #expect(RemoteKageAttachToggle.action(isAttached: true, availability: available) == .detach)
    #expect(RemoteKageAttachToggle.action(isAttached: false, availability: .unavailable("no zmx")) == nil)
  }

  @Test func theTooltipsNameIt() {
    let shortcut = AppShortcuts.attachRemoteTab
    #expect(RemoteKageAttachToggle.help(isAttached: false, hostName: "mini-1", shortcut: shortcut).hasSuffix("(⌘⇧A)"))
    #expect(RemoteKageAttachToggle.help(isAttached: true, hostName: "mini-1", shortcut: shortcut).hasSuffix("(⌘⇧A)"))
    #expect(RemoteKageAttachToggle.help(isAttached: false, hostName: "mini-1", shortcut: nil).contains("⌘⇧A") == false)
  }
}
