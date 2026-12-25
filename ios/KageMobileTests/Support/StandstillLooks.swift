import QuartzCore
import SwiftUI
import UIKit

@testable import KageMobileKit

/// Which parts of the numbered lines of a card were in sight while it stood still with nothing over it. The app isn't
/// asked: this looks at the screen itself, all the time, also between two steps of a test.
@MainActor
final class StandstillLooks {
  private struct Place: Equatable {
    var room: CGRect
    var offset: CGFloat
    var content: CGSize
  }

  /// Shorter than the app's own tenth of a second, because the looks here come at other times than the app's.
  private static let rest: CFTimeInterval = 0.06

  private let card: ShownCard
  private var timer: Timer?
  private var place: Place?
  private var since: CFTimeInterval = 0
  private var isLookedAt = false
  private var samples = 0
  /// Which tenths of each line were in sight.
  private var shown: [Int: Set<Int>] = [:]
  private(set) var places: [String] = []
  private var rests: [Place] = []
  private var restsBefore = 0

  init(of card: ShownCard) {
    self.card = card
    let timer = Timer(timeInterval: 0.015, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.look() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  nonisolated deinit {}

  func ends() {
    timer?.invalidate()
    timer = nil
  }

  func thePersonDoesSomething() { restsBefore = rests.count }

  /// Where the card came to rest and then stood elsewhere in the same room, though the person did nothing more.
  func movesByItself() -> [String] {
    let since = rests.dropFirst(restsBefore)
    return zip(since, since.dropFirst()).compactMap { rest, next in
      guard abs(rest.offset - next.offset) > 0.5, rest.room.isAlmost(next.room) else { return nil }
      return "from \(rest.offset) to \(next.offset), \(rest.content.height) and \(next.content.height) high"
    }
  }

  func missing(of count: Int) -> [Int] { (1...count).filter { shown[$0]?.count != 10 } }

  private func look() {
    guard let scroll = card.scrolling, !Presentations.cover(scroll), let seen = try? card.seen() else {
      place = nil
      return
    }
    let now = Place(room: seen, offset: scroll.contentOffset.y, content: scroll.contentSize)
    if now != place { (place, since, isLookedAt, samples) = (now, CACurrentMediaTime(), false, 0) }
    samples += 1
    guard !isLookedAt, samples > 2, CACurrentMediaTime() - since >= Self.rest else { return }
    isLookedAt = true
    let lines = card.numberedLines()
    let room = seen.insetBy(dx: 0, dy: -1)
    for (line, frame) in lines {
      for tenth in 0..<10 where room.contains(y: frame.minY + frame.height * (CGFloat(tenth) + 0.5) / 10) {
        shown[line, default: []].insert(tenth)
      }
    }
    let inSight = lines.filter { $0.frame.maxY > seen.minY && $0.frame.minY < seen.maxY }.map(\.line)
    rests.append(now)
    places.append("\(Int(now.offset)): \(inSight.min() ?? 0) to \(inSight.max() ?? 0)")
  }
}

extension ShownCard {
  func numberedLines() -> [(line: Int, frame: CGRect)] {
    AccessibilityClient.elements(in: app.window.window).compactMap { element in
      (element.accessibilityLabel ?? "").firstMatch(of: #/step (\d+) /#).flatMap { Int($0.1) }
        .map { ($0, element.accessibilityFrame) }
    }
  }
}

extension CGRect {
  fileprivate func isAlmost(_ other: CGRect) -> Bool {
    abs(minY - other.minY) < 0.5 && abs(maxY - other.maxY) < 0.5 && abs(width - other.width) < 0.5
  }

  fileprivate func contains(y place: CGFloat) -> Bool { place >= minY && place <= maxY }
}
