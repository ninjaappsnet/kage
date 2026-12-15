import Foundation
import Testing

@testable import KageMobileKit

/// The reads alone, where nothing but their number limits how many are under way at once.
extension NotificationReadExplorerTests {
  @Test(.timeLimit(.minutes(10)), arguments: [Set<ReadsRecord.Item>(), [.second]])
  func everyOrderOfAnyNumberOfReadsHidesWhatItShould(unlisted: Set<ReadsRecord.Item>) throws {
    var walk = try ReadsWalk(unlisted: unlisted)
    try walk.explore()
    #expect(walk.worlds.count >= 4_000)
    #expect(walk.mostUnderWay == 3)
  }
}

/// Tries every event in every world. The reads are a value, so no world has to be walked to again.
struct ReadsWalk {
  typealias Item = ReadsRecord.Item
  typealias Scope = ReadsRecord.Scope

  struct Broken: Error, CustomStringConvertible { var description: String }

  struct Place {
    var record: ReadsRecord
    var reads = NotificationReads()
    var asks = 0
    var actions: [Scope: UUID] = [:]
    var way: [String] = []
  }

  private(set) var worlds: Set<ReadsRecord> = []
  private(set) var steps = 0
  private(set) var mostUnderWay = 0
  private var ahead: [Place]
  private let unlisted: Set<Item>
  private let snapshots: [Set<Item>: MacSnapshot]
  private var found: [Place] = []

  init(unlisted: Set<Item>) throws {
    self.unlisted = unlisted
    var snapshots: [Set<Item>: MacSnapshot] = [:]
    for number in 0..<8 {
      let written = Set(Item.allCases.filter { number & (1 << $0.rawValue) != 0 })
      let news = ReadsRecord.news(written, unlisted: unlisted)
      snapshots[written] = try MacSnapshot.decode(MacSnapshot.studio().answer([NewsPhone.place: news]).output)
    }
    self.snapshots = snapshots
    ahead = [Place(record: ReadsRecord(unread: [.first, .second], unlisted: unlisted))]
  }

  mutating func explore() throws {
    while let place = ahead.popLast() {
      for next in try nexts(of: place) {
        steps += 1
        try check(next)
        mostUnderWay = max(mostUnderWay, next.record.claims.values.count { !$0.isSettled })
        if worlds.insert(next.record).inserted { ahead.append(next) }
      }
    }
  }

  private func nexts(of place: Place) throws -> [Place] {
    var nexts: [Place] = []
    func go(_ name: String, _ change: (inout Place) throws -> Void) rethrows {
      var next = place
      next.way.append(name)
      try change(&next)
      nexts.append(next)
    }
    if !place.record.unread.contains(.third), !place.record.claims.isEmpty {
      go("the third arrives") { $0.record.unread.insert(.third) }
    }
    if let before = place.record.unreadWhenAsked {
      for written in Set([before, place.record.unread]) {
        try go("a snapshot says \(written)") { next in
          next.record.arrives(written)
          next.reads.take(try snapshot(written), number: next.asks)
        }
      }
    } else {
      go("a snapshot is asked for") { next in
        next.record.ask()
        next.asks += 1
      }
    }
    for tap in Item.allCases.map(ReadsRecord.Tap.one) + [.all] { try go("\(tap) is tapped") { try take(tap, &$0) } }
    for (scope, claim) in place.record.claims where !claim.isSettled {
      for (name, finish) in Self.endings(of: scope) { go("\(scope) \(name)") { finish(&$0) } }
    }
    return nexts
  }

  private func take(_ tap: ReadsRecord.Tap, _ next: inout Place) throws {
    let action = UUID()
    let notification: UUID? = if case .one(let item) = tap { Item.ids[item] } else { nil }
    let worktree = try snapshot(next.record.reported).worktree(NewsPhone.place)
    guard let worktree else { throw Broken(description: "The snapshot has no worktree.") }
    let requests = next.reads.begin(action, notification, in: worktree)
    let scope = next.record.scope(of: tap)
    let expected = (scope?.requests ?? []).map {
      DeviceGateRequest.readNotifications(worktreeID: NewsPhone.place, notificationID: $0.flatMap { Item.ids[$0] })
    }
    guard requests == expected else { throw Broken(description: "\(next.way): sends \(requests), not \(expected)") }
    guard let scope else { return }
    next.record.begin(scope)
    next.actions[scope] = action
  }

  private static func endings(of scope: Scope) -> [(String, (inout Place) -> Void)] {
    var endings: [(String, (inout Place) -> Void)] = [
      (
        "is carried out",
        { place in
          place.record.unread.subtract(scope.items)
          place.record.settle(scope, isLost: false)
          place.finish(scope, .carriedOut, isFromMac: true)
        }
      ),
      (
        "isn't sent",
        { place in
          place.record.fail(scope)
          place.finish(scope, .failed("no"), isFromMac: false)
        }
      ),
    ]
    let items = scope.items.sorted { $0.rawValue < $1.rawValue }
    for refused in scope.isWhole ? [scope.items] : items.map({ [$0] }) {
      endings.append(
        (
          "is refused for \(refused)",
          { place in
            place.record.unread.subtract(scope.items.subtracting(refused))
            if scope.requests.count > 1 {
              place.record.settle(scope, isLost: true)
            } else {
              place.record.fail(scope)
            }
            place.finish(scope, .failed("no"), isFromMac: true)
          }
        ))
    }
    for count in scope.isWhole ? [0, items.count] : Array(0...items.count) {
      endings.append(
        (
          "is lost after \(count)",
          { place in
            place.record.unread.subtract(items.suffix(count))
            place.record.settle(scope, isLost: true)
            place.finish(scope, .unknown("no"), isFromMac: false)
          }
        ))
    }
    return endings
  }

  private func check(_ place: Place) throws {
    guard let worktree = try snapshot(place.record.reported).worktree(NewsPhone.place) else { return }
    let (listed, more) = place.reads.unread(in: worktree)
    if let mismatch = place.record.mismatch(listed.map(\.id), count: listed.count + more, place.reads.problems) {
      throw Broken(description: "\(mismatch) after \(place.way)")
    }
  }

  private func snapshot(_ written: Set<Item>) throws -> MacSnapshot {
    guard let snapshot = snapshots[written] else { throw Broken(description: "No snapshot says \(written).") }
    return snapshot
  }
}

extension ReadsWalk.Place {
  fileprivate mutating func finish(_ scope: ReadsRecord.Scope, _ outcome: ActionOutcome, isFromMac: Bool) {
    guard let action = actions.removeValue(forKey: scope) else { return }
    reads.finish(action, outcome, isFromMac: isFromMac, snapshotsAsked: asks)
  }
}
