import Foundation
import Testing
import UIKit

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct UseWatchTests {
  private final class Event: UIEvent {
    private let kind: UIEvent.EventType
    private let time: TimeInterval

    init(_ kind: UIEvent.EventType, at time: TimeInterval) { (self.kind, self.time) = (kind, time) }

    nonisolated deinit {}

    override var type: UIEvent.EventType { kind }
    override var timestamp: TimeInterval { time }
  }

  @Test
  func everyTouchScrollAndKeyCountsAsUseButAtMostOnceASecondAndNoneIsTaken() {
    var uses = 0
    let watch = UseWatch { uses += 1 }
    let events = [
      Event(.touches, at: 10), Event(.touches, at: 10.5), Event(.scroll, at: 11), Event(.presses, at: 12),
      Event(.hover, at: 14), Event(.motion, at: 15), Event(.transform, at: 16),
    ]
    for (event, expected) in zip(events, [1, 1, 2, 3, 3, 3, 4]) {
      #expect(!watch.shouldReceive(event), "it takes part in the touch")
      #expect(uses == expected, "\(event.type.rawValue) at \(event.timestamp)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aTouchAnywhereInTheAppKeepsTypingUnlocked() async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    let watches = typing.window.window.gestureRecognizers?.compactMap { $0 as? UseWatch } ?? []
    let watch = try #require(watches.first)
    #expect(watches.count == 1)
    await phone.show(.list)
    for minute in 1...3 {
      await phone.wait(.seconds(240))
      await phone.after { _ = watch.shouldReceive(Event(.touches, at: TimeInterval(minute * 240))) }
      #expect(phone.content.lock == .unlocked, "locked though the list was touched a minute ago")
    }
    phone.suspend(for: TypingPhone.fiveMinutes)
    await phone.after { _ = watch.shouldReceive(Event(.touches, at: 2_000)) }
    #expect(phone.content.lock == .locked, "a touch after the five minutes renews them")
    #expect(phone.biometrics.asked == 1)
  }
}
