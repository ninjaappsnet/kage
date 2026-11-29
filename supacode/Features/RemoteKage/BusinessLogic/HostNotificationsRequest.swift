import Foundation

/// What a viewing Mac asks of this Kage's notifications through
/// `kage host notifications` (socket query `host-notifications`). The parameter
/// names are the CLI's (`HostCommand.Notifications`); keep both sides in step.
nonisolated enum HostNotificationsRequest: Equatable, Sendable {
  /// Mark one notification of the worktree read, or all of them when `notificationID` is nil.
  case read(worktreeID: String, notificationID: UUID?)
  /// Remove one notification of the worktree, or all of them when `notificationID` is nil.
  case dismiss(worktreeID: String, notificationID: UUID?)

  static let resource = "host-notifications"

  enum Failure: Error, Equatable, Sendable {
    case unknownAction(String)
    case missing(String)
    case invalidNotificationID(String)

    var message: String {
      switch self {
      case .unknownAction(let action): "Unknown notifications action \"\(action)\"."
      case .missing(let field): "Missing \(field)."
      case .invalidNotificationID(let value): "\(value) is not a notification UUID."
      }
    }
  }

  static func parse(_ params: [String: String]) -> Result<Self, Failure> {
    let action = params["action"] ?? ""
    guard action == "read" || action == "dismiss" else { return .failure(.unknownAction(action)) }
    guard let encoded = params["worktreeID"]?.trimmingCharacters(in: .whitespacesAndNewlines), !encoded.isEmpty else {
      return .failure(.missing("worktreeID"))
    }
    // The CLI passes the worktree id as `worktree list` prints it (percent-encoded).
    let worktreeID = encoded.removingPercentEncoding ?? encoded
    var notificationID: UUID?
    if let raw = params["notificationID"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      guard let parsed = UUID(uuidString: raw) else { return .failure(.invalidNotificationID(raw)) }
      notificationID = parsed
    }
    return .success(
      action == "read"
        ? .read(worktreeID: worktreeID, notificationID: notificationID)
        : .dismiss(worktreeID: worktreeID, notificationID: notificationID))
  }
}
