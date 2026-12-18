import Foundation
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension ChatFeatureTests {
  private struct Screen {
    let app: AppWithMac
    let reader: AccessibilityClient

    @MainActor var scroll: UIScrollView? {
      app.window.window.all(UIScrollView.self).filter { $0.bounds.height > 300 }.max {
        $0.contentSize.height < $1.contentSize.height
      }
    }

    @MainActor var isAtEnd: Bool {
      guard let scroll, scroll.contentSize.height > 0 else { return false }
      let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
      return scroll.contentOffset.y >= end - 2
    }

    @MainActor func top(of text: String) -> CGFloat? { reader.element(text)?.accessibilityFrame.minY }
  }

  private static let words = String(repeating: "Some words that fill a line or two of the screen. ", count: 4)

  private static func talk(_ count: Int) -> ChatPages {
    ChatPages(rows: (1...count).map { .assistant(text: "Number \($0). \(words)") })
  }

  private static func text(_ number: Int) -> String {
    "Number \(number). \(words)".trimmingCharacters(in: .whitespaces)
  }

  private func open(_ page: DeviceChatPage, _ activity: MacSnapshot.Activity = .idle) async throws -> Screen {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: .withClaude(activity)))
    app.open(MacSnapshot.firstTab)
    #expect(await app.window.becomes { !app.mac.chats.isEmpty }, "no chat is opened")
    app.mac.sendChat(.opened(page))
    return Screen(app: app, reader: reader)
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageItsAnswerAndAStepAreShownAsText() async throws {
    let page = ChatPages(rows: [
      .user(text: "Make it friendlier", images: 0), .assistant(text: "It **now** says `hello`."),
      .step(toolUseID: "t1", name: "Bash", summary: "Run the tests"),
      .result(toolUseID: "t1", isError: false, isHidden: false),
    ]).page(1...4)
    let screen = try await open(page)
    #expect(await screen.reader.finds { $0.contains("Make it friendlier") } != nil)
    let answer = await screen.reader.finds { $0.contains("It now says hello.") }
    #expect(answer != nil, "the answer isn't formatted: \(screen.reader.labels)")
    let found = await screen.reader.finds { $0.contains("Run the tests") }
    let step = try #require(found, "\(screen.reader.labels)")
    #expect(step.accessibilityActivate())
    #expect(await screen.app.window.becomes { screen.app.mac.chats.first?.asks.count == 1 })
    let details = DeviceChatDetails(
      conversation: "first", toolUseID: "t1", path: nil, input: "make test", diff: nil, output: "12 tests passed",
      isCut: false)
    screen.app.mac.sendChat(.details(details))
    #expect(await screen.reader.finds { $0.contains("make test") } != nil, "\(screen.reader.labels)")
    #expect(await screen.reader.finds { $0.contains("12 tests passed") } != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func theChatOpensAtTheNewestMessageAndStaysThereWhileTheReaderIsAtTheEnd() async throws {
    let talk = Self.talk(42)
    let screen = try await open(talk.page(1...40))
    #expect(await screen.reader.finds(Self.text(40)) != nil, "opens somewhere else: \(screen.reader.labels)")
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    screen.app.mac.sendChat(.added(talk.page(41...42)))
    #expect(await screen.reader.finds(Self.text(42)) != nil)
    #expect(await screen.app.window.becomes { screen.isAtEnd }, "the new message is under the edge")
    #expect(screen.reader.element("Jump to Newest") == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func aNewMessageDoesNotMoveWhatIsReadFurtherUpAndAButtonLeadsToTheEnd() async throws {
    let talk = Self.talk(42)
    let screen = try await open(talk.page(1...40))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    let scroll = try #require(screen.scroll)
    scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentOffset.y - 2_000), animated: false)
    let button = try #require(await screen.reader.finds("Jump to Newest"), "nothing leads back to the end")
    let read = try #require(screen.reader.labels.first { $0.hasPrefix("Number") && (screen.top(of: $0) ?? 0) > 200 })
    let before = try #require(screen.top(of: read))
    screen.app.mac.sendChat(.added(talk.page(41...42)))
    #expect(await screen.app.window.becomes { screen.app.connection?.chat.rows?.upTo == 420 })
    #expect(await screen.app.window.becomes(within: 1) { abs((screen.top(of: read) ?? 0) - before) > 1 } == false)
    #expect(button.accessibilityActivate())
    #expect(await screen.reader.finds(Self.text(42)) != nil)
    #expect(await screen.app.window.becomes { screen.isAtEnd })
  }

  @Test(.timeLimit(.minutes(1)))
  func olderMessagesLoadWhenTheReaderReachesTheTopAndWhatIsReadStaysInPlace() async throws {
    let talk = Self.talk(60)
    let screen = try await open(talk.page(31...60))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    #expect(screen.app.mac.chats.first?.asks.isEmpty == true, "loads older messages before the reader is there")
    let scroll = try #require(screen.scroll)
    for _ in 1...60 where scroll.contentOffset.y > -scroll.adjustedContentInset.top {
      let top = -scroll.adjustedContentInset.top
      scroll.setContentOffset(CGPoint(x: 0, y: max(top, scroll.contentOffset.y - 400)), animated: false)
      _ = await screen.app.window.becomes(within: 0.05) { false }
    }
    let asked = await screen.app.window.becomes { screen.app.mac.chats.first?.asks.count == 1 }
    #expect(asked, "\(screen.app.mac.chats.first?.asks ?? [])")
    let read = Self.text(31)
    let before = try #require(await screen.reader.finds(read)?.accessibilityFrame.minY)
    screen.app.mac.sendChat(.older(talk.page(1...30)))
    #expect(await screen.app.window.becomes { screen.app.connection?.chat.rows?.from == 0 })
    _ = await screen.app.window.becomes(within: 1) { false }
    let after = try #require(screen.top(of: read), "what was read went off the screen: \(screen.reader.labels)")
    #expect(abs(after - before) < 60, "what was read jumped by \(after - before)")
  }
}

extension ChatFallbackTests {
  private func open(_ frame: DeviceChatFrame) async throws -> (AppWithMac, AccessibilityClient) {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: .withClaude()))
    app.open(MacSnapshot.firstTab)
    #expect(await app.window.becomes { !app.mac.chats.isEmpty }, "no chat is opened")
    app.mac.sendChat(frame)
    return (app, reader)
  }

  @Test(.timeLimit(.minutes(1)))
  func anUnreadableConversationOffersTheTerminalInItsPlace() async throws {
    let (app, reader) = try await open(.unreadable)
    let reason = "This conversation can't be read. Claude Code on this Mac may have changed its format."
    #expect(await reader.finds(reason) != nil, "\(reader.labels)")
    let button = try #require(await reader.finds("Open Terminal"))
    #expect(button.accessibilityActivate())
    #expect(await app.window.becomes { app.mac.channels.count == 1 && app.mac.chats.isEmpty })
    app.mac.send(.screen("the terminal"))
    #expect(await reader.finds("the terminal") != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func anEntryThatCannotBeShownSaysSoBetweenTheOthers() async throws {
    let talk = ChatPages(rows: [.assistant(text: "before"), .notShown, .assistant(text: "after")])
    let (_, reader) = try await open(.opened(talk.page(1...3)))
    let before = try #require(await reader.finds("before"))
    let line = try #require(await reader.finds("This part can't be shown here."), "\(reader.labels)")
    let after = try #require(await reader.finds("after"))
    #expect(before.accessibilityFrame.maxY <= line.accessibilityFrame.minY)
    #expect(line.accessibilityFrame.maxY <= after.accessibilityFrame.minY)
  }
}
