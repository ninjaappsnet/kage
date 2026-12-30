import AppKit
import ComposableArchitecture
import Foundation
import Sharing
import SwiftUI
import Testing

@testable import supacode

/// The switch for approving plans and the choice below it, in made-up defaults.
@MainActor
struct ClaudePlanApprovalSwitchTests {
  private typealias Samples = ClaudeQuestionSamples

  private struct Settings: Equatable {
    var sendsBack: Bool
    var approves: Bool
    var mode: ClaudeModeAfterPlan

    static var now: Self {
      @Shared(.sendsClaudesPlansBackFromDevices) var sendsBack
      @Shared(.approvesClaudesPlansFromDevices) var approves
      @Shared(.claudesModeAfterApproval) var mode
      return Self(sendsBack: sendsBack, approves: approves, mode: mode)
    }
  }

  private static func withDefaults(
    versions: ClaudePlanVersionsClient? = nil, _ body: (UserDefaults) throws -> Void
  ) rethrows {
    let defaults = UserDefaults.inMemory
    try withDependencies {
      $0.defaultAppStorage = defaults
      if let versions { $0.claudePlanVersions = versions }
    } operation: {
      try body(defaults)
    }
  }

  @Test func bothAreOffAndAskingUntilThePersonSaysSo() {
    Self.withDefaults { defaults in
      #expect(Settings.now == Settings(sendsBack: false, approves: false, mode: .alwaysAsks))
      ClaudePlanSwitches.sendBack(true)
      #expect(Settings.now == Settings(sendsBack: true, approves: false, mode: .alwaysAsks))
      ClaudePlanSwitches.approve(true)
      ClaudePlanSwitches.goOn(in: .auto)
      #expect(defaults.bool(forKey: "approvesClaudesPlansFromDevices"))
      #expect(defaults.string(forKey: "claudesModeAfterApproval") == "auto")
    }
  }

  @Test(arguments: ["bypassPermissions", "dontAsk", "plan", ""]) func aModeKageDoesNotOfferIsAlwaysAsks(
    _ stored: String
  ) {
    Self.withDefaults { defaults in
      defaults.set(stored, forKey: "claudesModeAfterApproval")
      #expect(Settings.now.mode == .alwaysAsks)
    }
  }

  @Test func theChoiceStartsAtAlwaysAsksEachTimeTheSwitchIsTurnedOn() {
    Self.withDefaults { _ in
      ClaudePlanSwitches.sendBack(true)
      for mode in ClaudeModeAfterPlan.allCases {
        ClaudePlanSwitches.approve(true)
        #expect(Settings.now == Settings(sendsBack: true, approves: true, mode: .alwaysAsks))
        ClaudePlanSwitches.goOn(in: mode)
        #expect(Settings.now.mode == mode)
        ClaudePlanSwitches.approve(false)
      }
    }
  }

  @Test func aStoredChoiceDoesNotSurviveTurningTheSwitchOn() {
    Self.withDefaults { defaults in
      ClaudePlanSwitches.sendBack(true)
      defaults.set("auto", forKey: "claudesModeAfterApproval")
      ClaudePlanSwitches.approve(true)
      #expect(Settings.now == Settings(sendsBack: true, approves: true, mode: .alwaysAsks))
    }
  }

  @Test func theUpperSwitchTurnsApprovingOffAndNeverBackOn() {
    Self.withDefaults { _ in
      ClaudePlanSwitches.sendBack(true)
      ClaudePlanSwitches.approve(true)
      ClaudePlanSwitches.goOn(in: .auto)
      ClaudePlanSwitches.sendBack(false)
      #expect(Settings.now == Settings(sendsBack: false, approves: false, mode: .alwaysAsks))
      ClaudePlanSwitches.sendBack(true)
      #expect(Settings.now == Settings(sendsBack: true, approves: false, mode: .alwaysAsks))
    }
  }

  /// Defaults can be written by hand, without the pane that turns both off.
  @Test func theUpperSwitchTurnedOnNeverBringsApprovingAlong() {
    Self.withDefaults { defaults in
      defaults.set(true, forKey: "approvesClaudesPlansFromDevices")
      defaults.set("auto", forKey: "claudesModeAfterApproval")
      #expect(Settings.now == Settings(sendsBack: false, approves: true, mode: .auto))
      ClaudePlanSwitches.sendBack(true)
      #expect(Settings.now == Settings(sendsBack: true, approves: false, mode: .alwaysAsks))
    }
  }

  @Test func approvingCannotBeTurnedOnAlone() {
    Self.withDefaults { _ in
      ClaudePlanSwitches.approve(true)
      #expect(!Settings.now.approves)
    }
  }

  @Test func kageFollowsTheSwitchesAndTheChoice() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    try Self.withDefaults { _ in
      let kage = ClaudeRequests.followingTheSwitches(isTried: { _ in false })
      #expect(!kage.mayApprovePlans)
      ClaudePlanSwitches.sendBack(true)
      #expect(!kage.mayApprovePlans)
      let hook = FakeHookConnection()
      let id = UUID()
      let plan = ClaudePlanSamples.plan
      try #require(kage.ask(id: id, tab: Samples.tab, plan: plan, access: try sample.access(), from: hook.connection))
      let listed = {
        kage.list(tab: Samples.tab, withPlans: true, withApprovals: true).map { $0.plan?.approval }
      }
      #expect(listed() == [nil])
      ClaudePlanSwitches.approve(true)
      #expect(kage.mayApprovePlans && listed() == [.untried(version: ClaudePlanFileSample.version)])
      ClaudePlanSwitches.goOn(in: .auto)
      #expect(listed() == [.offered(.auto)])
      ClaudePlanSwitches.approve(false)
      #expect(!kage.mayApprovePlans && listed() == [nil])
      #expect(kage.answer(.approve(id), tab: Samples.tab) == .refused)
      #expect(hook.answers.isEmpty && !hook.wasClosed)
    }
  }

  /// Defaults can be written by hand, without the pane that turns both off.
  @Test func approvingLeftOnUnderAnUpperSwitchThatIsOffApprovesNothing() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    try Self.withDefaults { defaults in
      ClaudePlanSwitches.sendBack(true)
      ClaudePlanSwitches.approve(true)
      ClaudePlanSwitches.goOn(in: .auto)
      let kage = ClaudeRequests.followingTheSwitches(isTried: { _ in true })
      let hook = FakeHookConnection()
      let id = UUID()
      let plan = ClaudePlanSamples.plan
      try #require(kage.ask(id: id, tab: Samples.tab, plan: plan, access: try sample.access(), from: hook.connection))
      defaults.set(false, forKey: "sendsClaudesPlansBackFromDevices")
      #expect(Settings.now == Settings(sendsBack: false, approves: true, mode: .auto))
      #expect(!kage.mayApprovePlans)
      #expect(kage.answer(.approve(id), tab: Samples.tab) == .closed)
      #expect(hook.answers.isEmpty && hook.wasClosed)
    }
  }

  @Test func onlyTheSettingsPaneWritesThem() throws {
    var (naming, turning): (Set<String>, Set<String>) = ([], [])
    for folder in ["supacode", "supacode-cli", "SupacodeSettingsShared", "SupacodeSettingsFeature"] {
      let root = KageSources.root.appending(path: folder)
      let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
      for case let file as URL in files where file.pathExtension == "swift" {
        let source = try String(contentsOf: file, encoding: .utf8)
        if source.contains("approvesClaudesPlansFromDevices") || source.contains("claudesModeAfterApproval") {
          naming.insert(file.lastPathComponent)
        }
        if source.contains("ClaudePlanSwitches.") { turning.insert(file.lastPathComponent) }
      }
    }
    #expect(
      naming == ["ClaudePlanSwitches.swift", "ClaudeRequests.swift", "ClaudePlanApprovalSettingsSection.swift"])
    #expect(turning == ["ClaudePlansSettingsSection.swift", "ClaudePlanApprovalSettingsSection.swift"])
    for name in turning.union(["ClaudeRequests.swift"]) {
      let path = "supacode/Features/ClaudeRequests/" + name
      let source = try String(contentsOf: KageSources.root.appending(path: path), encoding: .utf8)
      for token in ["withLock", "Binding($", "UserDefaults"] {
        #expect(!source.contains(token), "\(name) has \(token)")
      }
    }
  }

  @Test func theWordsInSettingsAreTheAgreedOnes() {
    #expect(ClaudePlanApprovalWords.name == "Approve Claude's plans from your devices")
    let needsTheOther = """
      This switch needs the one above: it can be turned on only while that one is on, and turning that one off turns \
      this one off too.
      """
    #expect(
      ClaudePlanApprovalWords.help(isOffered: true)
        == "Add a button to the plans in the Kage app that lets Claude start, in the mode chosen here")
    #expect(ClaudePlanApprovalWords.help(isOffered: false) == needsTheOther)
    #expect(
      ClaudePlanApprovalWords.explanation == """
        Adds a second button to a plan's card in the Kage app. One tap on it, from any of your paired devices, makes \
        Claude leave plan mode and start, in the mode chosen here, whatever mode that tab was in before the plan. The \
        button works once every line of the plan was on the screen, and only while typing is unlocked on the device. \
        If the plan's file or this choice changed after the card was drawn, nothing is approved. \(needsTheOther)
        """)
    #expect(ClaudePlanApprovalWords.choice == "After an approval Claude")
    #expect(
      ClaudeModeAfterPlan.allCases.map(\.choice)
        == ["always asks", "changes files without asking", "goes on in auto mode"])
    #expect(
      ClaudeModeAfterPlan.allCases.map(\.inShort) == [
        "Asks before changes and commands.",
        "Changes files in the project without asking; asks for other commands.",
        "Changes files, runs commands and may push, without asking you.",
      ])
    #expect(
      ClaudeModeAfterPlan.allCases.map(\.explanation) == [
        [
          """
          Claude asks before it changes a file or runs a command, except for commands that only read and for what your \
          own Claude settings allow.
          """
        ],
        [
          """
          Claude creates, changes, moves and deletes files in the project without asking. For other commands it asks, \
          in the terminal only.
          """
        ],
        [
          """
          Claude changes files, runs commands and pushes to the project's repository, its default branch too, without \
          asking you. A check by Claude Code blocks what it judges risky, but it can be wrong.
          """,
          """
          Where auto mode isn't available in a tab, Claude goes on without it. With Claude Code 2.1.358 it then went \
          on in the mode that always asks. The button on your device can't tell and still names auto.
          """,
        ],
      ])
    for mode in ClaudeModeAfterPlan.allCases {
      let below = ClaudePlanApprovalWords.below(mode, tried: [], installed: nil)
      #expect(Array(below.prefix(mode.explanation.count)) == mode.explanation && !below.isEmpty)
    }
  }

  private static func show(_ body: (NSView) throws -> Void) rethrows {
    let form = Form {
      ClaudePlansSettingsSection()
      ClaudePlanApprovalSettingsSection()
    }
    let host = NSHostingView(rootView: form.formStyle(.grouped))
    host.frame = NSRect(x: 0, y: 0, width: 600, height: 1400)
    let window = NSWindow(contentRect: host.frame, styleMask: [], backing: .buffered, defer: true)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try body(host)
  }

  private static func views<Kind: NSView>(_ kind: Kind.Type, in view: NSView) -> [Kind] {
    [view as? Kind].compactMap(\.self) + view.subviews.flatMap { views(kind, in: $0) }
  }

  @Test func theLowerSwitchWorksOnlyWhileTheUpperOneIsOn() throws {
    let versions = ClaudePlanVersionsClient(tried: { [] }, installed: { nil })
    try Self.withDefaults(versions: versions) { _ in
      try Self.show { host in
        let update = {
          RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
          host.layoutSubtreeIfNeeded()
        }
        let switches = { Self.views(NSSwitch.self, in: host) }
        try #require(switches().count == 2)
        #expect(switches().map(\.isEnabled) == [true, false])
        switches()[0].performClick(nil)
        update()
        #expect(switches().map(\.isEnabled) == [true, true])
        #expect(Settings.now == Settings(sendsBack: true, approves: false, mode: .alwaysAsks))
        switches()[1].performClick(nil)
        update()
        #expect(Settings.now == Settings(sendsBack: true, approves: true, mode: .alwaysAsks))
        switches()[0].performClick(nil)
        update()
        #expect(Settings.now == Settings(sendsBack: false, approves: false, mode: .alwaysAsks))
        #expect(switches().map(\.state) == [.off, .off] && switches().map(\.isEnabled) == [true, false])
      }
    }
  }

  @Test func theSectionStandsRightBelowTheOneForSendingBack() throws {
    let source = try String(
      contentsOf: KageSources.root.appending(path: "supacode/Features/DeviceAccess/Views/DeviceSettingsView.swift"),
      encoding: .utf8)
    let words = source.split(whereSeparator: \.isWhitespace)
    let upper = try #require(words.firstIndex(of: "ClaudePlansSettingsSection()"))
    #expect(words[upper + 1] == "ClaudePlanApprovalSettingsSection()")
  }
}
