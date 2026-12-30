import Foundation
import SupacodeSettingsShared

/// Hands the last look at a plan's file and the tried versions to `ClaudeRequests`, which names no type of the device
/// gate.
nonisolated struct ClaudePlanApprovalAccess: Sendable {
  /// Takes the plan on the card, the place of its file and the version of the Claude that asks, as its hook told them.
  /// Nil where the file isn't that plan already, or can't be looked at.
  typealias Read = @Sendable (_ plan: ClaudePlan, _ path: String, _ version: String?) -> Self?

  /// The asking Claude's version, nil when it isn't a whole one.
  var version: String?
  var isAsShown: @Sendable () -> Bool

  static let live = reading(with: .live)

  static func reading(with calls: MacGuardedPlaces.Calls) -> Read {
    { plan, path, version in
      let look = ClaudePlanLastLook(path: path, text: plan.text, calls: calls)
      guard look.isAsShown() else { return nil }
      return Self(
        version: version.flatMap { ClaudePlanApproval.isWholeVersion($0) ? $0 : nil }, isAsShown: look.isAsShown)
    }
  }

  static func triedVersions() -> [String] { ClaudePlanVersions(folder: SupacodePaths.baseDirectory).all() }
}
