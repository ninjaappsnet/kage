import Foundation

enum SessionWatchProblem: LocalizedError, Equatable {
  case refused(exitStatus: Int, reason: String)
  case unreadable

  /// How much of what the Mac says is read as its reason.
  static let longestReason = 1_024

  static func refused(exitStatus: Int, saying output: Data) -> Self {
    .refused(
      exitStatus: exitStatus,
      reason: (String(bytes: output, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
  }

  var errorDescription: String? {
    switch self {
    case .refused(_, let reason): reason.isEmpty ? "The Mac refused to show this session." : reason
    case .unreadable: "Kage on the Mac sent something this app can't read. Update Kage on both."
    }
  }
}
