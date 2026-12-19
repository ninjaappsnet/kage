import Foundation

public struct TerminalSize: Hashable, Sendable {
  var rows: Int
  var columns: Int
}

/// One `kage1 type`: input goes into a session, which keeps its size. What it prints comes from the watch.
struct MacAttachment: Sendable {
  enum End: Equatable, Sendable {
    case ended
    case refused(String)
    case failed
  }

  /// Writes now or not at all; returns whether it was handed to the connection.
  var write: @Sendable (Data) -> Bool
  var close: @Sendable () -> Void
  /// Returns when the session takes no more input, with why.
  var end: @Sendable () async -> End
}
