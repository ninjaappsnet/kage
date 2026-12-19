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
      return abs(scroll.contentOffset.y - end) < 2
    }

    @MainActor var numbers: [String: CGFloat] {
      let numbers = reader.messages.filter { $0.label.hasPrefix("Number") && (0...800).contains($0.top) }
      return Dictionary(numbers.map { ($0.label, $0.top) }, uniquingKeysWith: min)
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

  private func openStep(_ name: String, _ summary: String, titled title: String, _ details: DeviceChatDetails)
    async throws -> Screen
  {
    let screen = try await open(
      ChatPages(rows: [.step(toolUseID: details.toolUseID, name: name, summary: summary)]).page(1...1))
    let step = try #require(await screen.reader.finds { $0.contains(title) }, "\(screen.reader.labels)")
    #expect(step.accessibilityActivate())
    #expect(await screen.app.window.becomes { screen.app.mac.chats.first?.asks.count == 1 })
    screen.app.mac.sendChat(.details(details))
    return screen
  }

  @Test(.timeLimit(.minutes(1)))
  func anOpenedQuestionReadsAsAQuestion() async throws {
    let input = #"{"questions": [{"question": "Today or Monday?", "options": [{"label": "Today"}]}]}"#
    let details = DeviceChatDetails(
      conversation: "first", toolUseID: "t1", path: nil, input: input, diff: nil, output: nil, isCut: false)
    let screen = try await openStep("AskUserQuestion", "", titled: "Question", details)
    #expect(await screen.reader.finds("Today or Monday?") != nil, "\(screen.reader.labels)")
    #expect(screen.reader.labels.contains { $0.contains("Today") && !$0.contains("Monday") })
    #expect(!screen.reader.labels.contains { $0.contains("{") })
  }

  @Test(.timeLimit(.minutes(1)))
  func aFileNamedInTheStepsLineIsNotNamedAgainBelowIt() async throws {
    let details = DeviceChatDetails(
      conversation: "first", toolUseID: "t1", path: "/app/A.swift", input: "", diff: [.added("new line")], output: nil,
      isCut: false)
    let screen = try await openStep("Edit", "/app/A.swift", titled: "Edit", details)
    #expect(await screen.reader.finds { $0.contains("new line") } != nil, "\(screen.reader.labels)")
    #expect(screen.reader.element("/app/A.swift") == nil)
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

  @Test(.timeLimit(.minutes(1)), arguments: [3, 4, 5, 6, 40])
  func theEndStaysInViewWhenALineComesUnderTheChat(messages: Int) async throws {
    let screen = try await open(Self.talk(messages).page(1...messages))
    let newest = Self.text(messages)
    #expect(await screen.reader.finds(newest) != nil)
    let bottom = { screen.app.window.window.bounds.maxY }
    screen.app.mac.end()
    #expect(await screen.reader.finds { $0.hasPrefix("Not live.") } != nil)
    let status = try #require(await screen.reader.finds { $0.hasPrefix("Not live.") })
    _ = await screen.app.window.becomes(within: 0.5) { false }
    let message = try #require(screen.reader.element(newest), "the newest message isn't on screen")
    #expect(message.accessibilityFrame.maxY <= min(status.accessibilityFrame.minY, bottom()))
  }

  @Test(.timeLimit(.minutes(1)))
  func aNewMessageDoesNotMoveWhatIsReadFurtherUpAndAButtonLeadsToTheEnd() async throws {
    let talk = Self.talk(43)
    let screen = try await open(talk.page(1...40))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    let scroll = try #require(screen.scroll)
    scroll.drag(to: scroll.contentOffset.y - 2_000)
    let button = try #require(await screen.reader.finds("Jump to Newest"), "nothing leads back to the end")
    let read = try #require(screen.reader.labels.first { $0.hasPrefix("Number") && (screen.top(of: $0) ?? 0) > 200 })
    let before = try #require(screen.top(of: read))
    screen.app.mac.sendChat(.added(talk.page(41...42)))
    #expect(await screen.app.window.becomes { screen.app.connection?.chat.rows?.upTo == 420 })
    #expect(await screen.app.window.becomes(within: 1) { abs((screen.top(of: read) ?? 0) - before) > 1 } == false)
    #expect(button.accessibilityActivate())
    #expect(await screen.reader.finds(Self.text(42)) != nil)
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    #expect(await screen.app.window.becomes { screen.reader.element("Jump to Newest") == nil })
    screen.app.mac.sendChat(.added(talk.page(43...43)))
    #expect(await screen.reader.finds(Self.text(43)) != nil)
    #expect(await screen.app.window.becomes { screen.isAtEnd }, "stops following after the jump")
    _ = await screen.app.window.becomes(within: 1) { false }
    #expect(screen.isAtEnd)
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
      scroll.drag(to: max(top, scroll.contentOffset.y - 400))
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

extension ChatFeatureTests {
  private static func mixed(_ count: Int) -> ChatPages {
    ChatPages(
      rows: (1...count).map { number in
        switch number % 5 {
        case 0: .assistant(text: "Number \(number)\n\n| a | b |\n|---|---|\n| one | two |\n| three | four |")
        case 1: .user(text: "Number \(number)", images: 1)
        case 2: .assistant(text: "Number \(number)\n\n" + String(repeating: "- an item of a list\n", count: 12))
        case 3: .step(toolUseID: "t\(number)", name: "Bash", summary: "Number \(number)")
        default:
          .assistant(
            text: "Number \(number)\n\n```swift\n" + String(repeating: "let answer = 42\n", count: 20) + "```")
        }
      })
  }

  @Test(.timeLimit(.minutes(1)))
  func scrollingUpThroughLongAndShortMessagesMovesThemNoFurtherThanTheFinger() async throws {
    let screen = try await open(Self.mixed(60).page(1...60))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    let scroll = try #require(screen.scroll)
    var jumps: [CGFloat] = []
    for _ in 1...25 {
      let before = screen.numbers
      scroll.drag(to: scroll.contentOffset.y - 150)
      _ = await screen.app.window.becomes(within: 0.1) { false }
      let after = screen.numbers
      jumps += before.compactMap { label, top in after[label].map { $0 - top - 150 } }.filter { abs($0) > 8 }
    }
    #expect(jumps.isEmpty, "messages jumped by \(jumps)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aStepOpenedAtTheEndStaysUnderTheFinger() async throws {
    var talk = Self.talk(30)
    talk.rows.append(.step(toolUseID: "t1", name: "Bash", summary: "Run the tests"))
    let screen = try await open(talk.page(1...31))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    let step = try #require(await screen.reader.finds { $0.contains("Run the tests") })
    let before = step.accessibilityFrame.minY
    #expect(step.accessibilityActivate())
    #expect(await screen.app.window.becomes { screen.app.mac.chats.first?.asks.count == 1 })
    let output = (1...20).map { "line \($0)" }.joined(separator: "\n")
    let details = DeviceChatDetails(
      conversation: "first", toolUseID: "t1", path: nil, input: "make test", diff: nil, output: output, isCut: false)
    screen.app.mac.sendChat(.details(details))
    #expect(await screen.reader.finds { $0.contains("make test") } != nil)
    let after = try #require(await screen.reader.finds { $0.contains("Run the tests") }).accessibilityFrame.minY
    #expect(abs(after - before) < 8, "the step moved by \(after - before)")
  }
}

extension ChatFeatureTests {
  private func dropsAndComesBack(_ screen: Screen) async throws {
    let chats = screen.app.mac.allChats.count
    screen.app.mac.end()
    try #require(await screen.reader.finds { $0.hasPrefix("Not live.") } != nil)
    let generation = try #require(screen.app.connection?.generation)
    screen.app.send(.projects(.macs(.element(id: screen.app.paired.id, action: .retryDue(generation)))))
    try #require(await screen.app.connects(answering: .withClaude()))
    try #require(await screen.app.window.becomes { screen.app.mac.allChats.count == chats + 1 })
  }

  @Test(.timeLimit(.minutes(1)))
  func afterACutTheScreenShowsTheMessagesWrittenInThePlacesOfTheOldOnes() async throws {
    let before = ChatPages(conversation: "first", rows: (1...4).map { .assistant(text: "early \($0)") })
    let after = ChatPages(
      conversation: "rewound", rows: [before.rows[0]] + (2...4).map { .assistant(text: "later \($0)") })
    let screen = try await open(before.page(1...4))
    #expect(await screen.reader.finds("early 4") != nil)
    try await dropsAndComesBack(screen)
    screen.app.mac.sendChat(.opened(after.page(1...4)))
    for text in ["early 1", "later 2", "later 3", "later 4"] {
      #expect(await screen.reader.finds(text) != nil, "\(text) is missing: \(screen.reader.labels)")
    }
    for text in ["early 2", "early 3", "early 4"] {
      #expect(screen.reader.element(text) == nil, "\(text) is still on screen: \(screen.reader.labels)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func whatIsReadStaysInPlaceThroughADropWhenTheNewMessagesJoinTheShownOnes() async throws {
    let talk = Self.talk(42)
    let screen = try await open(talk.page(1...40))
    #expect(await screen.app.window.becomes { screen.isAtEnd })
    let scroll = try #require(screen.scroll)
    scroll.drag(to: scroll.contentOffset.y - 2_000)
    #expect(await screen.reader.finds("Jump to Newest") != nil)
    _ = await screen.app.window.becomes(within: 0.5) { false }
    let read = try #require(screen.reader.labels.first { $0.hasPrefix("Number") && (screen.top(of: $0) ?? 0) > 200 })
    let before = try #require(screen.top(of: read))
    try await dropsAndComesBack(screen)
    screen.app.mac.sendChat(.opened(talk.page(30...42)))
    #expect(await screen.app.window.becomes { screen.app.connection?.chat.rows?.upTo == 420 })
    _ = await screen.app.window.becomes(within: 1) { false }
    #expect(screen.app.connection?.chat.rows?.from == 0)
    let after = try #require(screen.top(of: read), "what was read went off the screen: \(screen.reader.labels)")
    #expect(abs(after - before) < 8, "jumped by \(after - before)")
  }
}

extension UIScrollView {
  fileprivate func drag(to offset: CGFloat) { setContentOffset(CGPoint(x: 0, y: offset), animated: false) }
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
    let rounding = 0.5
    #expect(before.accessibilityFrame.maxY <= line.accessibilityFrame.minY + rounding)
    #expect(line.accessibilityFrame.maxY <= after.accessibilityFrame.minY + rounding)
  }
}
