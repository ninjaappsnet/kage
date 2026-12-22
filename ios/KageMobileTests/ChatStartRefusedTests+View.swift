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

  @Test(.timeLimit(.minutes(1)))
  func afterTheMinuteTheReasonStandsAtTheBoxAlone() async throws {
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
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .asks, words: "trust this folder")))
    let words = "Claude asks something first: trust this folder. Answer it in the terminal."
    try #require(await reader.finds(words) != nil, "\(reader.labels)")
    let tab = try #require(app.state.projects.chatStart.starts[place]?.tab)
    app.send(.projects(.chatStart(.patienceOver(place, tab: tab))))
    #expect(await reader.finds(where: { $0.contains("Nothing was sent. " + words) }) != nil, "\(reader.labels)")
    #expect(await app.window.becomes { reader.element(words) == nil }, "\(reader.labels)")
    #expect(reader.all("Open Terminal").count == 1, "\(reader.labels)")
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
}
