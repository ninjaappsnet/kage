import Foundation

/// The tabs devices asked for by id since Kage started. An id opens one tab, however often it is asked for.
@MainActor
enum StartedClaudeTabs {
  /// The gate reads its raw value.
  nonisolated enum Phase: String, CaseIterable, Sendable {
    case open
    case closed
  }

  private static var known: Set<UUID> = []

  /// Nil when the tab couldn't be opened. Its id is free then.
  static func open(_ id: UUID, exists: Bool, make: () -> Bool) -> Phase? {
    if !exists {
      guard !known.contains(id) else { return .closed }
      guard make() else { return nil }
    }
    known.insert(id)
    return .open
  }
}
