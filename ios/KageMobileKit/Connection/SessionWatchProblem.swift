import Foundation

enum SessionWatchProblem: LocalizedError, Equatable {
  case refused(exitStatus: Int, reason: String)
  case unreadable

  var errorDescription: String? {
    switch self {
    case .refused(_, let reason): reason.isEmpty ? "The Mac refused to show this session." : reason
    case .unreadable: "Kage on the Mac sent something this app can't read. Update Kage on both."
    }
  }
}
