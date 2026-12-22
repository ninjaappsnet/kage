import Foundation

@testable import KageMobileKit

extension MacChat {
  static let none = MacChat(frames: AsyncThrowingStream { $0.finish() }, ask: { _ in })
}

/// A made-up conversation file: every row is 10 bytes long, so row 3 begins at 20 and ends at 30.
struct ChatPages {
  static let rowLength: Int64 = 10

  var conversation = "first"
  var rows: [DeviceChatEntry.Kind]
  /// The paths a row names, by its number.
  var names: [Int: [String]] = [:]

  func page(_ numbers: ClosedRange<Int>) -> DeviceChatPage {
    page(from: numbers.lowerBound - 1, upTo: numbers.upperBound)
  }

  func page(from: Int, upTo: Int) -> DeviceChatPage {
    DeviceChatPage(
      conversation: conversation, from: Int64(from) * Self.rowLength, upTo: Int64(upTo) * Self.rowLength,
      entries: (from + 1..<upTo + 1).map { row in
        DeviceChatEntry(
          id: Self.id(row: row), kind: rows[row - 1], isCut: false,
          names: names[row]?.map { ClaudeNamedPath(text: $0, path: $0) })
      },
      mark: upTo > 0 ? mark(upTo) : nil)
  }

  func mark(_ row: Int) -> String { "mark of \(rows[row - 1])" }

  static func id(row: Int) -> DeviceChatEntry.ID { "\(Int64(row - 1) * rowLength).0" }

  static func talk(_ count: Int, conversation: String = "first") -> ChatPages {
    ChatPages(
      conversation: conversation,
      rows: (1...count).map { .assistant(text: "\(conversation) \($0)") })
  }

  static func empty(_ conversation: String = "first") -> DeviceChatPage {
    DeviceChatPage(conversation: conversation, from: 0, upTo: 0, entries: [])
  }
}

extension ChatLine {
  var text: String {
    switch kind {
    case .message(let text, _): "> " + text
    case .reply(let text): text
    case .step(let step): "[\(step.name)] \(step.summary)"
    case .compacted: "compacted"
    case .problem(let text): "! " + text
    case .notShown: "not shown"
    case .sent(let message, _): "… " + message.text
    }
  }
}

extension MacSnapshot {
  /// Claude Code runs in both tabs, or only in those given.
  static func withClaude(
    _ activity: Activity = .idle, in tabs: [Tab.ID] = [firstTab, secondTab], firstRuns: Bool = true
  ) -> MacSnapshot {
    var snapshot = studio(firstRuns: firstRuns)
    for index in snapshot.repositories[0].worktrees[0].tabs.indices
    where tabs.contains(snapshot.repositories[0].worktrees[0].tabs[index].id) {
      snapshot.repositories[0].worktrees[0].tabs[index].agents = [Agent(kind: "claude", activity: activity)]
    }
    return snapshot
  }
}

extension PhoneWithMac {
  var chat: ChatContent { ChatContent(state) }
  var chatTexts: [String] { chat.lines.map(\.text) }
  var chatAsks: [DeviceChatAsk] { mac.allChats.last?.asks ?? [] }

  func openChat(_ tab: MacSnapshot.Tab.ID = MacSnapshot.firstTab, showing page: DeviceChatPage? = nil) async {
    await connect(answering: .withClaude())
    await send(.viewed(.tab(tab)))
    if let page { await theMac { $0.sendChat(.opened(page)) } }
  }

  func reconnect(answering snapshot: MacSnapshot = .withClaude()) async {
    await wait(.seconds(1))
    await theMac { $0.accept() }
    await theMac { $0.answer(.success(snapshot.answer)) }
  }

  func nextSnapshot(_ snapshot: MacSnapshot) async {
    await wait(.seconds(10))
    await theMac { $0.answer(.success(snapshot.answer)) }
  }
}
