import Foundation
import Sharing

nonisolated extension SharedKey where Self == AppStorageKey<Bool>.Default {
  static var approvesClaudesPlansFromDevices: Self {
    Self[.appStorage("approvesClaudesPlansFromDevices"), default: false]
  }
}

nonisolated extension SharedKey where Self == AppStorageKey<ClaudeModeAfterPlan>.Default {
  static var claudesModeAfterApproval: Self { Self[.appStorage("claudesModeAfterApproval"), default: .alwaysAsks] }
}

/// Turns the two switches about plans and the choice below them for the Settings pane. Nothing else writes them.
@MainActor
enum ClaudePlanSwitches {
  /// Turned off, it turns approving off too, so that approving never comes back by itself.
  static func sendBack(_ isOn: Bool) {
    @Shared(.sendsClaudesPlansBackFromDevices) var sends
    if !isOn { approve(false) }
    $sends.withLock { $0 = isOn }
  }

  /// The choice starts at the mode that asks each time.
  static func approve(_ isOn: Bool) {
    @Shared(.sendsClaudesPlansBackFromDevices) var sends
    @Shared(.approvesClaudesPlansFromDevices) var approves
    if !isOn { $approves.withLock { $0 = false } }
    goOn(in: .alwaysAsks)
    if isOn, sends { $approves.withLock { $0 = true } }
  }

  static func goOn(in mode: ClaudeModeAfterPlan) {
    @Shared(.claudesModeAfterApproval) var chosen
    $chosen.withLock { $0 = mode }
  }
}
