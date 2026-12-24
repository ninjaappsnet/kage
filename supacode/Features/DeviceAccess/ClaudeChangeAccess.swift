import Foundation

/// Hands a file change and the last look at its file to `ClaudeRequests`, which names no type of the device gate.
nonisolated struct ClaudeChangeAccess: Sendable {
  /// Why a change stays in the terminal. Never says a path or a value.
  nonisolated struct Problem: Error, Equatable {
    var words: String
    /// The change passed every guard and is too much for a card.
    var isTooLong: Bool

    init(_ silence: ClaudeFileChange.Silence) {
      (words, isTooLong) = (silence.rawValue, silence == .tooLong || silence == .tooLarge)
    }
  }

  /// What fits on a card, for Settings to name.
  nonisolated enum Most {
    static let lines = ClaudeFileChange.mostRows
    static let shownBytes = ClaudeFileChange.longestDrawn
    static let fileBytes = ClaudeFileChange.largestFile
  }

  /// Takes Claude Code's message as its hook got it and the folder of the tab as Kage knows it.
  typealias Read = @Sendable (_ message: Data, _ project: String) -> Result<Self, Problem>

  var change: ClaudeChange
  var isAsShown: @Sendable () -> Bool

  static let live = reading(with: .live)

  static func reading(with calls: MacGuardedPlaces.Calls) -> Read {
    { message, project in
      do throws(ClaudeFileChange.Silence) {
        let look = try ClaudeChangeLastLook(message, ClaudeFileChangeReader(project: project, calls: calls))
        return .success(Self(change: look.change, isAsShown: look.isAsShown))
      } catch {
        return .failure(Problem(error))
      }
    }
  }
}
