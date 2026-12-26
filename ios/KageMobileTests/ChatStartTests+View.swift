import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension ChatStartTests {
  private func shown(_ snapshot: MacSnapshot = .thatStartsClaude()) async throws -> (AppWithMac, AccessibilityClient) {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: snapshot))
    return (app, reader)
  }

  private func answer(_ app: AppWithMac, _ line: String) {
    app.typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: Data(line.utf8))))
  }

  @Test(.timeLimit(.minutes(1)))
  func newConversationIsAButtonOfEveryFolderOnItsProjectsPage() async throws {
    let snapshot = MacSnapshot.thatStartsClaude()
    let (app, reader) = try await shown(snapshot)
    for project in snapshot.repositories {
      try await app.openPage(project.id)
      for worktree in project.worktrees {
        #expect(await reader.finds("New Conversation in \(worktree.name)") != nil, "\(reader.labels)")
      }
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func fromTheButtonToTheFirstMessageWithTheTabOnScreenBeforeTheMacListsIt() async throws {
    let (app, reader) = try await shown()
    let notes = try #require(
      app.state.projects.macs.first?.snapshot?.repositories.first { $0.worktrees.contains { $0.name == "notes" } })
    try await app.openPage(notes.id)
    try await app.tap("New Conversation in notes")
    #expect(await reader.finds("Claude starts here on Studio with your first message.") != nil, "\(reader.labels)")
    #expect(await reader.finds(where: { $0.contains("Personal") }) != nil, "\(reader.labels)")
    try #require(await app.window.becomes { self.box(app) != nil })
    let box = try #require(box(app))
    #expect(await app.window.becomes { box.isFirstResponder }, "the box waits for a tap")
    box.insertText("hello")
    let send = try #require(await reader.finds("Send"), "\(reader.labels)")
    try #require(await app.window.becomes { !send.accessibilityTraits.contains(.notEnabled) })
    #expect(send.accessibilityActivate())
    try #require(await app.window.becomes { app.typing.connection?.stage == .opening })
    app.typing.accept()
    try #require(await app.window.becomes { app.typing.runsInFlight == 1 })
    #expect(await reader.finds("Opening a tab on Studio") != nil, "\(reader.labels)")
    answer(app, "{\"tab\":\"open\"}\n")
    #expect(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
    #expect(await reader.finds(where: { $0.hasSuffix("Claude is starting…") }) != nil, "\(reader.labels)")
    #expect(await reader.finds("Your message goes out as soon as Claude is ready.") != nil, "\(reader.labels)")
    #expect(app.typing.said.isEmpty)
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .asks, words: "trust this folder")))
    let words = "Claude asks something first: trust this folder. Answer it in the terminal."
    #expect(await reader.finds(words) != nil, "\(reader.labels)")
    #expect(await reader.finds("Open Terminal") != nil)
    app.mac.sendChat(.opened(ChatPages.empty("new")))
    #expect(
      await app.window.becomes { app.typing.said.map(\.message.text) == ["hello"] }, "\(app.state.projects.chatStart)")
    #expect(await reader.finds("Sending…") != nil, "\(reader.labels)")
  }

  private func box(_ app: AppWithMac) -> ComposeTextView? {
    app.window.window.rootViewController?.presentedViewController?.view.first(ComposeTextView.self)
  }
}
