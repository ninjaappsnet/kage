import Testing
import UIKit

@testable import KageMobileKit

/// A test has no finger, so it says that one is on the card while it moves it.
extension ShownCard {
  var lines: CardLines? { app.window.first(CardLinesView.Content.self)?.lines }

  func withAFinger(_ body: () async throws -> Void) async throws {
    let lines = try #require(lines, "the card has no lines")
    let finger = lines.isMovedByAFinger
    lines.isMovedByAFinger = { _ in true }
    defer { lines.isMovedByAFinger = finger }
    try await body()
  }

  /// A finger takes the card from its first line to its end, and the app looks at every place on the way.
  func readsDown() async throws {
    try scrollToTheTop()
    try await withAFinger {
      await frames(3)
      for _ in 0..<600 where !isAtItsEnd {
        try scroll(by: seen().height * 0.8)
        await frames(2)
      }
    }
    try #require(isAtItsEnd, "\(places)")
  }

  func frames(_ count: Int) async {
    var seen = 0
    _ = await app.window.becomes(within: 5) {
      seen += 1
      return seen > count
    }
  }
}
