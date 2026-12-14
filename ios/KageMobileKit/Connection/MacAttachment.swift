import Foundation

struct TerminalSize: Hashable, Sendable {
  var rows: Int
  var columns: Int
}

/// One `kage1 attach`: input goes in, what the session prints is read and thrown away.
struct MacAttachment: Sendable {
  enum End: Equatable, Sendable {
    case ended
    case refused(String)
    case failed
  }

  /// Writes now or not at all; returns whether it was handed to the connection.
  var write: @Sendable (Data) -> Bool
  var resize: @Sendable (TerminalSize) -> Void
  var close: @Sendable () -> Void
  /// Returns when the attach is over, with why.
  var end: @Sendable () async -> End
}
