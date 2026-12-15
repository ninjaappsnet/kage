import Foundation

@testable import KageMobileKit

/// What was asked of the Mac and what should show for it, kept apart from the app's own record.
struct ReadsRecord: Hashable {
  enum Item: Int, Hashable, CaseIterable {
    case first
    case second
    case third

    static let ids = Dictionary(uniqueKeysWithValues: allCases.map { ($0, UUID()) })

    var notification: [String: Any] { MacNews.notification(Self.ids[self] ?? UUID(), at: Double(rawValue)) }
  }

  enum Tap: Hashable {
    case one(Item)
    case all
  }

  /// What one tap asked for: these, one after the other, or the worktree as a whole.
  struct Scope: Hashable {
    var items: Set<Item>
    var isWhole = false

    /// Newest first, as they are shown and sent.
    var requests: [Item?] { isWhole ? [nil] : items.sorted { $0.rawValue > $1.rawValue } }

    func overlaps(_ other: Scope) -> Bool { isWhole || other.isWhole || !items.isDisjoint(with: other.items) }
  }

  enum Stage: Hashable {
    case waits
    case sent
    case answered
    case lost
  }

  struct Claim: Hashable {
    var stage = Stage.waits
    var isPartlyRefused = false
    /// The snapshot under way was asked for after this one was settled.
    var isSettledByTheNextSnapshot = false

    var isSettled: Bool { stage == .answered || stage == .lost }
  }

  /// Counted by the Mac but not listed.
  let unlisted: Set<Item>
  var unread: Set<Item>
  var reported: Set<Item> = []
  var unreadWhenAsked: Set<Item>?
  var claims: [Scope: Claim] = [:]
  var reasons: Set<Scope> = []

  init(unread: Set<Item>, unlisted: Set<Item> = []) { (self.unread, self.unlisted) = (unread, unlisted) }

  static func news(_ written: Set<Item>, unlisted: Set<Item>) -> MacNews {
    let listed = Item.allCases.filter(written.subtracting(unlisted).contains)
    return .unread(listed.map(\.notification), count: written.count)
  }

  private var isAllHidden: Bool { claims.keys.contains(where: \.isWhole) }

  var shown: Set<Item> {
    isAllHidden ? [] : claims.keys.reduce(reported.subtracting(unlisted)) { $0.subtracting($1.items) }
  }

  var count: Int { isAllHidden ? 0 : shown.count + reported.intersection(unlisted).count }

  /// What tapping this asks for now.
  func scope(of tap: Tap) -> Scope? {
    switch tap {
    case .one(let item): return shown.contains(item) ? Scope(items: [item]) : nil
    case .all:
      if count > shown.count { return Scope(items: Set(Item.allCases), isWhole: true) }
      return shown.isEmpty ? nil : Scope(items: shown)
    }
  }

  mutating func begin(_ scope: Scope) {
    reasons = reasons.filter { !$0.overlaps(scope) }
    claims[scope] = Claim()
  }

  mutating func fail(_ scope: Scope) {
    claims[scope] = nil
    reasons.insert(scope)
  }

  mutating func settle(_ scope: Scope, isLost: Bool) {
    let isDoubtful = isLost || claims[scope]?.isPartlyRefused == true
    claims[scope] = Claim(stage: isDoubtful ? .lost : .answered)
  }

  mutating func ask() {
    unreadWhenAsked = unread
    for (scope, claim) in claims where claim.isSettled { claims[scope]?.isSettledByTheNextSnapshot = true }
  }

  mutating func dropView() {
    unreadWhenAsked = nil
    for scope in claims.keys { claims[scope]?.isSettledByTheNextSnapshot = false }
  }

  mutating func arrives(_ written: Set<Item>) {
    (reported, unreadWhenAsked) = (written, nil)
    for (scope, claim) in claims where claim.isSettledByTheNextSnapshot {
      claims[scope] = nil
      if claim.stage == .lost { reasons.insert(scope) }
    }
    reasons = reasons.filter {
      $0.isWhole ? !written.isEmpty : !$0.items.isDisjoint(with: written.subtracting(unlisted))
    }
  }

  /// What the app shows instead, if it isn't this.
  func mismatch(_ ids: [UUID], count: Int, _ problems: [NotificationReads.Problem]) -> String? {
    let items = Set(Item.allCases.filter { Item.ids[$0].map(ids.contains) == true })
    if items != shown { return "\(items) show as unread, not \(shown)" }
    if count != self.count { return "\(count) are counted, not \(self.count)" }
    let given = problems.map { problem in
      problem.scope.notifications.map { asked in
        Scope(items: Set(Item.allCases.filter { Item.ids[$0].map(asked.contains) == true }))
      } ?? Scope(items: Set(Item.allCases), isWhole: true)
    }
    return Set(given) == reasons && given.count == reasons.count ? nil : "gives reasons for \(given), not \(reasons)"
  }
}
