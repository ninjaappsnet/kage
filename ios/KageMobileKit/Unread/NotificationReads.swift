import Foundation

/// The reads asked of one Mac that its snapshots haven't caught up with, laid over each snapshot.
///
/// A read hides what it is for at once. A refusal brings it back; otherwise it stays hidden until a snapshot asked
/// for after the Mac answered, or after the answer was lost. That snapshot then says what is unread.
struct NotificationReads: Equatable, Sendable {
  /// What a read is for.
  struct Scope: Equatable, Sendable {
    var worktree: MacSnapshot.Worktree.ID
    /// Nil for the whole worktree, asked for only when it has more unread than the Mac lists.
    var notifications: [MacSnapshot.Notification.ID]?

    func covers(_ notification: MacSnapshot.Notification.ID, in worktree: MacSnapshot.Worktree.ID) -> Bool {
      self.worktree == worktree && notifications?.contains(notification) ?? true
    }

    fileprivate func overlaps(_ other: Scope) -> Bool {
      guard worktree == other.worktree else { return false }
      guard let notifications else { return true }
      return notifications.contains { other.covers($0, in: worktree) }
    }
  }

  struct Read: Equatable, Sendable {
    var action: TypingAction.ID
    var scope: Scope
    var settled: Settled?
  }

  struct Settled: Equatable, Sendable {
    var snapshotsAsked: Int
    var doubt: String?
  }

  struct Problem: Equatable, Sendable {
    var scope: Scope
    var reason: String
  }

  private(set) var reads: [Read] = []
  private(set) var problems: [Problem] = []

  /// Returns what is to be sent: nothing for what is being marked read already, and for all of them one request each,
  /// so that one that arrives before the Mac hears about it stays unread.
  mutating func begin(
    _ action: TypingAction.ID, _ notification: MacSnapshot.Notification.ID?, in worktree: MacSnapshot.Worktree
  ) -> [DeviceGateRequest] {
    let (listed, unlisted) = unread(in: worktree)
    let wanted = listed.map(\.id).filter { notification == nil || $0 == notification }
    let isWhole = notification == nil && unlisted > 0
    guard isWhole || !wanted.isEmpty else { return [] }
    let scope = Scope(worktree: worktree.id, notifications: isWhole ? nil : wanted)
    problems.removeAll { $0.scope.overlaps(scope) }
    reads.append(Read(action: action, scope: scope))
    return (isWhole ? [nil] : wanted.map(Optional.some)).map {
      .readNotifications(worktreeID: worktree.id, notificationID: $0)
    }
  }

  /// `isFromMac` says that the Mac answered. With one of several refused, only its next snapshot says which.
  mutating func finish(
    _ action: TypingAction.ID, _ outcome: ActionOutcome, isFromMac: Bool, snapshotsAsked: Int
  ) {
    guard let index = reads.firstIndex(where: { $0.action == action }) else { return }
    let scope = reads[index].scope
    let isOneOfSeveral = isFromMac && (scope.notifications?.count ?? 1) > 1
    switch outcome {
    case .carriedOut: reads[index].settled = Settled(snapshotsAsked: snapshotsAsked)
    case .failed(let reason) where !isOneOfSeveral:
      reads.remove(at: index)
      problems.append(Problem(scope: scope, reason: reason))
    case .unknown(let reason), .failed(let reason):
      reads[index].settled = Settled(snapshotsAsked: snapshotsAsked, doubt: reason)
    }
  }

  mutating func take(_ snapshot: MacSnapshot, number: Int) {
    for read in reads {
      guard let settled = read.settled, settled.snapshotsAsked < number else { continue }
      reads.removeAll { $0.action == read.action }
      if let doubt = settled.doubt { problems.append(Problem(scope: read.scope, reason: doubt)) }
    }
    problems.removeAll { !Self.isUnread($0.scope, in: snapshot) }
  }

  func unread(in worktree: MacSnapshot.Worktree) -> (listed: [MacSnapshot.Notification], unlisted: Int) {
    let scopes = reads.map(\.scope).filter { $0.worktree == worktree.id }
    guard scopes.allSatisfy({ $0.notifications != nil }) else { return ([], 0) }
    let listed = worktree.news.unread.filter { notification in
      !scopes.contains { $0.covers(notification.id, in: worktree.id) }
    }
    return (listed, worktree.news.unlisted)
  }

  /// Why this one notification is still unread.
  func problem(of notification: MacSnapshot.Notification.ID, in worktree: MacSnapshot.Worktree.ID) -> String? {
    problems.last { $0.scope == Scope(worktree: worktree, notifications: [notification]) }?.reason
  }

  /// Why several or all of the worktree's are still unread.
  func problem(in worktree: MacSnapshot.Worktree.ID) -> String? {
    problems.last { $0.scope.worktree == worktree && $0.scope.notifications?.count != 1 }?.reason
  }

  private static func isUnread(_ scope: Scope, in snapshot: MacSnapshot) -> Bool {
    guard let news = snapshot.worktree(scope.worktree)?.news else { return false }
    guard let notifications = scope.notifications else { return !news.unread.isEmpty || news.unlisted > 0 }
    return news.unread.contains { notifications.contains($0.id) }
  }
}
