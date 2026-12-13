import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension SessionWatchTests {
  @Test(.timeLimit(.minutes(1)))
  func aTabWithoutARunningSessionSaysSoInPlaceOfAScreen() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: .studio(firstRuns: false)))
    app.open(MacSnapshot.firstTab)
    let notice = await reader.finds("This tab has no running session on the Mac.")
    let shown = try #require(notice, "the tab shows nothing and doesn't say why")
    #expect(shown.accessibilityFrame.height > 8)
    #expect(app.window.first(TerminalScrollView.self) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionThatEndedSaysSoAboveItsLastScreen() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    #expect(await app.shows(DeviceWatchScreen(rows: 24, columns: 80, content: Data("last words".utf8))))
    #expect(await reader.finds("last words") != nil)
    #expect(reader.element("This session has ended.") == nil)
    app.mac.send(.ended)
    let notice = await reader.finds("This session has ended.")
    let shown = try #require(notice, "nothing says the session ended")
    let screen = try #require(reader.element("last words"), "the last screen went away")
    let terminal = try #require(app.window.first(TerminalScrollView.self))
    #expect(shown.accessibilityFrame.height > 8)
    #expect(shown.accessibilityFrame.maxY <= terminal.frameInWindow.minY + terminal.adjustedContentInset.top + 1)
    #expect(screen.accessibilityFrame.height > 100)
  }

  @Test(.timeLimit(.minutes(1)))
  func aScreenThatIsNotLiveIsDimmedUnderABarThatSaysSo() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    let green = Data("\u{1B}[?25l\u{1B}[48;2;10;200;30m\u{1B}[2J".utf8)
    #expect(await app.shows(DeviceWatchScreen(rows: 24, columns: 80, content: green)))
    #expect(await app.window.becomes { app.window.first(TerminalScrollView.self)?.bounds.isEmpty == false })
    let terminal = try #require(app.window.first(TerminalScrollView.self))
    func colour() -> [UInt8] {
      let frame = terminal.frameInWindow
      return app.window.pixel(at: CGPoint(x: frame.midX, y: frame.minY + 60))
    }
    func isColour(_ expected: [Int]) -> Bool {
      let seen = colour()
      return seen.count == 3 && zip(seen, expected).allSatisfy { abs(Int($0) - $1) <= 4 }
    }
    #expect(await app.window.becomes { isColour([10, 200, 30]) }, "\(colour())")
    #expect(!reader.labels.contains { $0.hasPrefix("Not live") })

    app.mac.end()
    #expect(await app.window.becomes { app.connection.map(SessionContent.init)?.isLive == false })
    #expect(await app.window.becomes { isColour([132, 227, 142]) }, "a screen that isn't live looks live: \(colour())")
    let notice = try #require(app.connection.map(SessionContent.init)?.notice?.text)
    #expect(notice.hasPrefix("Not live."))
    let bar = try #require(await reader.finds(notice), "nothing says the screen isn't live")
    #expect(bar.accessibilityFrame.maxY <= terminal.frameInWindow.minY + terminal.adjustedContentInset.top + 1)
  }
}
