import Foundation

/// The reads and dismissals a viewer asked for that a host's snapshots have
/// not caught up with yet, kept per host and laid over each snapshot.
///
/// Why an overlay: the host's snapshot is polled every 5 s, so without it a
/// notification marked read here would sit in the sidebar for up to five
/// seconds and a request that fails would leave no trace. A request hides what
/// it targets the moment it is made. If the host refuses it, it is discarded
/// and the notifications come back. If the host accepts it, it stays until a
/// snapshot whose fetch STARTED after the acknowledgement arrives: a fetch
/// already in flight may have read the host before the change and would
/// otherwise bring the dot back for one tick.
nonisolated struct RemoteKageNotificationReads: Equatable, Sendable {
  /// What a request targets within one worktree.
  enum Scope: Hashable, Sendable {
    /// Every notification of the worktree.
    case all
    /// One notification, by the host's notification id.
    case one(String)
  }

  struct Entry: Equatable, Sendable, Identifiable {
    let id: Int
    var worktreeID: String
    var scope: Scope
    /// The host's fetch generation current when it acknowledged the request;
    /// nil while the command is still running. Only a snapshot fetched at a
    /// later generation is newer than the acknowledgement.
    var acknowledgedAfterFetch: Int?
  }

  private(set) var entries: [Entry] = []
  /// Never reused, so a late answer for a discarded request cannot hit a newer one.
  private var lastRequestID = 0

  var isEmpty: Bool { entries.isEmpty }

  /// Records a request and returns its id for `acknowledge` / `discard`.
  @discardableResult
  mutating func begin(worktreeID: String, scope: Scope) -> Int {
    lastRequestID += 1
    entries.append(Entry(id: lastRequestID, worktreeID: worktreeID, scope: scope, acknowledgedAfterFetch: nil))
    return lastRequestID
  }

  /// The host did it; `generation` is the host's latest fetch generation right now.
  mutating func acknowledge(_ requestID: Int, afterFetch generation: Int) {
    guard let index = entries.firstIndex(where: { $0.id == requestID }) else { return }
    entries[index].acknowledgedAfterFetch = generation
  }

  /// The host refused or could not be reached: forget the request.
  mutating func discard(_ requestID: Int) {
    entries.removeAll { $0.id == requestID }
  }

  /// A snapshot fetched at `generation` was applied: acknowledged requests
  /// older than that fetch are now part of the host's own state.
  mutating func snapshotApplied(fetchGeneration generation: Int) {
    entries.removeAll { entry in
      guard let acknowledged = entry.acknowledgedAfterFetch else { return false }
      return generation > acknowledged
    }
  }

  /// The worktree's notifications without the ones a pending request hides.
  func notifications(
    _ notifications: [HostSnapshot.Notification],
    worktreeID: String
  ) -> [HostSnapshot.Notification] {
    guard !entries.isEmpty else { return notifications }
    if hidesAll(worktreeID) { return [] }
    let hidden = hiddenIDs(worktreeID)
    return notifications.filter { !hidden.contains($0.id) }
  }

  /// The host's unread count for the worktree minus what pending requests
  /// cover. The host counts every unseen notification but lists only a few, so
  /// only hidden notifications that are listed can be subtracted.
  func unreadCount(_ count: Int, among notifications: [HostSnapshot.Notification], worktreeID: String) -> Int {
    guard !entries.isEmpty else { return count }
    if hidesAll(worktreeID) { return 0 }
    let hidden = hiddenIDs(worktreeID)
    return max(0, count - notifications.filter { hidden.contains($0.id) }.count)
  }

  private func hidesAll(_ worktreeID: String) -> Bool {
    entries.contains { $0.worktreeID == worktreeID && $0.scope == .all }
  }

  private func hiddenIDs(_ worktreeID: String) -> Set<String> {
    Set(
      entries.compactMap { entry in
        guard entry.worktreeID == worktreeID, case .one(let id) = entry.scope else { return nil }
        return id
      })
  }
}

/// The command line that carries a read or dismissal to the host. Pure, so the
/// exact arguments are testable.
nonisolated enum RemoteKageNotificationCommand {
  enum Action: String, Sendable {
    case read
    case dismiss
  }

  /// A read is one tiny socket round trip on the host.
  static let timeout: Duration = .seconds(15)

  /// `host notifications read|dismiss --worktree <id> [--id <id>]`; the worktree
  /// id goes percent-encoded, as the host's `worktree list` prints it, and no
  /// `--id` means every notification of the worktree.
  static func arguments(action: Action, worktreeID: String, notificationID: String?) -> [String] {
    var arguments = [
      "host", "notifications", action.rawValue,
      "--worktree", WorktreeStatusQueryResponse.encoded(id: worktreeID),
    ]
    if let notificationID {
      arguments += ["--id", notificationID]
    }
    return arguments
  }
}

extension HostSnapshot {
  /// Every notification id the host reports unread, across all worktrees.
  nonisolated var unreadNotificationIDs: Set<String> {
    var ids = Set<String>()
    for repository in repositories {
      for worktree in repository.worktrees {
        for notification in worktree.notifications ?? [] where !notification.isRead {
          ids.insert(notification.id)
        }
      }
    }
    return ids
  }
}
