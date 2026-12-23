import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension ChatStartRefusedTests {
  /// A tab with a Claude that somebody opened by hand, on a Mac whose Kage tells why a Claude isn't ready.
  private func openedByHand() async throws -> (AppWithMac, AccessibilityClient) {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: MacSnapshot.withClaude().starting(as: "work")))
    app.open(MacSnapshot.firstTab)
    try #require(await app.window.becomes { !app.mac.chats.isEmpty && !app.mac.requests.isEmpty })
    return (app, reader)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func onePromptIsToldOnceWithOneWayToTheTerminal(_ hasMessages: Bool) async throws {
    let (app, reader) = try await openedByHand()
    if hasMessages {
      app.mac.sendChat(.opened(ChatPages.talk(1).page(1...1)))
      try #require(await app.window.becomes { app.connection?.chat.rows != nil })
    }
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .asks, words: "trust this folder")))
    app.mac.list(ClaudeRequestList(requests: [], waiting: ClaudeWaiting(kind: .permission, words: "trust this folder")))
    try #require(await app.window.becomes { app.state.projects.chatAnswer.listed != nil })
    let words = "Claude asks something first: trust this folder. Answer it in the terminal."
    #expect(await reader.finds(where: { $0.contains(words) }) != nil, "\(reader.labels)")
    #expect(
      await app.window.becomes { !reader.labels.contains { $0.contains("asks for permission in the terminal") } },
      "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
    if !hasMessages { #expect(app.window.first(ComposeTextView.self) == nil && reader.element("Send") == nil) }
  }

  /// A first message whose minute is over, while Claude asks something with these words.
  private func afterTheMinute(asking question: String) async throws -> (AppWithMac, AccessibilityClient) {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: .thatStartsClaude()))
    let place = MacWorktree(mac: app.paired.id, worktree: ChatStartPhone.folder)
    for action in [ChatStartAction.newTapped(place), .textChanged(place, "hello"), .sendTapped(place)] {
      app.send(.projects(.chatStart(action)))
    }
    try #require(await app.window.becomes { app.typing.connection?.stage == .opening })
    app.typing.accept()
    try #require(await app.window.becomes { app.typing.runsInFlight == 1 })
    app.typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: Data("{\"tab\":\"open\"}\n".utf8))))
    try #require(await app.window.becomes { !app.mac.chats.isEmpty })
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .asks, words: question)))
    try #require(await reader.finds(where: { $0.contains(question) }) != nil, "\(reader.labels)")
    let tab = try #require(app.state.projects.chatStart.starts[place]?.tab)
    app.send(.projects(.chatStart(.patienceOver(place, tab: tab))))
    return (app, reader)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func aLongReasonLeavesTheBoxAndTheWayToTheTerminalInSightOverAKeyboard(_ size: UIContentSizeCategory) async throws {
    let words = "trust the files in the folder notes before it reads, edits or runs anything in it"
    let (app, reader) = try await afterTheMinute(asking: words)
    let window = app.window.window
    let screen = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
    window.frame = CGRect(x: 0, y: 0, width: screen.width, height: screen.height - 330)
    window.traitOverrides.preferredContentSizeCategory = size
    #expect(await reader.finds(where: { $0.contains("Nothing was sent. ") && $0.contains(words) }) != nil)
    _ = await app.window.becomes(within: 2) { false }
    var places = ""
    let isInSight = await app.window.becomes(within: 1) {
      guard let bar = window.all(UINavigationBar.self).last?.frameInWindow,
        let box = app.window.first(ComposeTextView.self)?.frameInWindow,
        let send = reader.element("Send")?.accessibilityFrame,
        let terminal = reader.element("Open Terminal")?.accessibilityFrame
      else { return false }
      places = "\(window.bounds): bar \(bar), box \(box), Send \(send), Open Terminal \(terminal)"
      return [box, send, terminal].allSatisfy { $0.minY >= bar.maxY - 1 && $0.maxY <= window.bounds.maxY + 1 }
        && box.height > 20
    }
    #expect(isInSight, "\(places)")
  }

  @Test(.timeLimit(.minutes(1)))
  func afterTheMinuteTheReasonStandsAtTheBoxAlone() async throws {
    let (app, reader) = try await afterTheMinute(asking: "trust this folder")
    let words = "Claude asks something first: trust this folder. Answer it in the terminal."
    #expect(await reader.finds(where: { $0.contains("Nothing was sent. " + words) }) != nil, "\(reader.labels)")
    #expect(await app.window.becomes { reader.element(words) == nil }, "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .shellBusy)))
    let later = "Nothing was sent. The shell in this tab is still busy, so Claude hasn't started there."
    #expect(await reader.finds(where: { $0.contains(later) }) != nil, "\(reader.labels)")
    #expect(!reader.labels.contains { $0.contains(words) }, "\(reader.labels)")
    #expect(reader.labels.count { $0.contains("still busy") } == 1, "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
    app.mac.sendChat(.starting(DeviceClaudeStart()))
    #expect(
      await reader.finds(where: { $0.contains("Nothing was sent. Claude isn't ready yet. The terminal shows why.") })
        != nil,
      "\(reader.labels)")
    #expect(!reader.labels.contains { $0.contains("still busy") }, "\(reader.labels)")
    #expect(reader.labels.count { $0.contains("isn't ready yet") } == 1, "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
    app.mac.list(ClaudeRequestList(requests: [AnswerSamples.request(1, AnswerSamples.colour)]))
    #expect(
      await reader.finds(where: { $0.contains("Nothing was sent. Tap Send once Claude is ready.") }) != nil,
      "\(reader.labels)")
    #expect(await app.window.becomes { reader.all("Open Terminal").isEmpty }, "\(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aStartWithoutAReasonHasAWayToTheTerminal(_ hasMessages: Bool) async throws {
    let (app, reader) = try await openedByHand()
    if hasMessages {
      app.mac.sendChat(.opened(ChatPages.talk(1).page(1...1)))
      try #require(await app.window.becomes { app.connection?.chat.rows != nil })
    }
    app.mac.sendChat(.starting(DeviceClaudeStart()))
    #expect(await reader.finds(where: { $0.hasSuffix("Claude is starting…") }) != nil, "\(reader.labels)")
    let terminal = try #require(await reader.finds("Open Terminal"), "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
    #expect(terminal.accessibilityActivate())
    #expect(await app.window.becomes { app.connection?.face == .terminal })
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aPromptWithACardIsAnsweredThereAndNotSentToTheTerminal(_ hasMessages: Bool) async throws {
    let (app, reader) = try await openedByHand()
    if hasMessages {
      app.mac.sendChat(.opened(ChatPages.talk(1).page(1...1)))
      try #require(await app.window.becomes { app.connection?.chat.rows != nil })
    }
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .asks)))
    let words = "Claude asks something first"
    try #require(await reader.finds(where: { $0.contains(words) }) != nil, "\(reader.labels)")
    app.mac.list(ClaudeRequestList(requests: [AnswerSamples.request(1, AnswerSamples.colour)]))
    #expect(await reader.finds("Send to Claude") != nil, "\(reader.labels)")
    #expect(await app.window.becomes { !reader.labels.contains { $0.contains(words) } }, "\(reader.labels)")
    #expect(reader.labels.contains { $0.contains("Claude is starting…") }, "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == (hasMessages ? 1 : 0), "\(reader.labels)")
    app.mac.list(ClaudeRequestList(requests: []))
    #expect(await reader.finds(where: { $0.contains(words) }) != nil, "\(reader.labels)")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func theStartingPlaceStaysBetweenTheBarAndALongCard(_ text: UIContentSizeCategory) async throws {
    let (app, reader) = try await openedByHand()
    let window = app.window.window
    window.frame = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
    window.traitOverrides.preferredContentSizeCategory = text
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .shellBusy)))
    try #require(await reader.finds("Open Terminal") != nil, "\(reader.labels)")
    let questions = [AnswerSamples.colour, AnswerSamples.fruit, AnswerSamples.colour, AnswerSamples.fruit]
    app.mac.list(ClaudeRequestList(requests: [ClaudeRequest(id: AnswerSamples.request(1).id, questions: questions)]))
    try #require(await reader.finds("Your own words") != nil, "\(reader.labels)")
    let bar = try #require(window.all(UINavigationBar.self).last).frameInWindow.maxY
    var places = ""
    let isBetween = await app.window.becomes(within: 3) {
      guard let title = reader.labels.first(where: { $0.hasSuffix("Claude is starting…") }),
        let begins = reader.element(title)?.accessibilityFrame,
        let reason = reader.labels.first(where: { $0.contains("still busy") }),
        let ends = reader.element(reason)?.accessibilityFrame,
        let card = window.all(UITextView.self).first?.cardAround?.frameInWindow
      else { return false }
      let scroll = window.all(UIScrollView.self).first { $0.frameInWindow.maxY <= card.minY + 1 }?.frameInWindow
      places = "bar \(bar), start \(begins.minY) to \(ends.maxY), scrolls in \(scroll.debugDescription), card \(card)"
      return begins.minY >= bar - 1 && (ends.maxY <= card.minY + 1 || scroll != nil)
    }
    #expect(isBetween, "\(places)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theStartingPlaceStandsInTheMiddle() async throws {
    let (app, reader) = try await openedByHand()
    let window = app.window.window
    window.frame = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .shellBusy)))
    var place = CGRect.null
    let isInTheMiddle = await app.window.becomes(within: 10) {
      place = reader.element("Open Terminal")?.accessibilityFrame ?? .null
      return abs(place.midX - window.bounds.midX) <= 1
    }
    #expect(isInTheMiddle, "\(place) in \(window.bounds)")
  }
}

extension UIView {
  fileprivate var cardAround: UIScrollView? {
    sequence(first: self, next: \.superview).dropFirst().compactMap { $0 as? UIScrollView }.first
  }
}
