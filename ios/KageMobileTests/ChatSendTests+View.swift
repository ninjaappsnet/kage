import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// A chat as the device shows it.
@MainActor
struct ShownChat {
  let app: AppWithMac
  let reader: AccessibilityClient

  /// Without a page the conversation is still on its way.
  init(
    showing page: DeviceChatPage? = ChatPages.talk(2).page(1...2), answering snapshot: MacSnapshot = .withClaude()
  ) async throws {
    app = try AppWithMac()
    reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: snapshot))
    app.open(MacSnapshot.firstTab)
    let hasOpened = await app.window.becomes { [app] in !app.mac.chats.isEmpty }
    try #require(hasOpened, "no chat was opened")
    if let page { app.mac.sendChat(.opened(page)) }
  }

  var window: ShownWindow { app.window }

  func box() async throws -> ComposeTextView {
    try #require(await window.becomes { window.first(ComposeTextView.self) != nil }, "the chat has no message box")
    return try #require(window.first(ComposeTextView.self))
  }

  func write(_ text: String) async throws {
    let box = try await box()
    try #require(box.becomeFirstResponder())
    box.insertText(text)
    try #require(await window.becomes { app.state.projects.drafts.values.first == text })
  }

  func tap(_ label: String) async throws {
    let button = try #require(await reader.finds(label), "\(reader.labels)")
    try #require(await window.becomes { !button.accessibilityTraits.contains(.notEnabled) }, "\(label) is off")
    try #require(button.accessibilityActivate())
  }

  func goesOut() async -> Bool {
    _ = await window.becomes(within: 3) {
      app.typing.connection?.stage == .opening || app.typing.runsInFlight == 1
    }
    if app.typing.connection?.stage == .opening { app.typing.accept() }
    return await window.becomes { app.typing.runsInFlight == 1 }
  }

  func answer(_ outcome: DeviceSayOutcome) throws {
    let id = try #require(app.typing.said.last).message.id
    let line = try DeviceSayWire.line(.answered(id: id, outcome: outcome))
    app.typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: line)))
  }
}

extension ChatSendTests {
  @Test(.timeLimit(.minutes(1)))
  func returnMakesALineAndCommandReturnSends() async throws {
    let chat = try await ShownChat()
    let box = try await chat.box()
    try #require(box.becomeFirstResponder())
    box.insertText("Make it")
    try KeyPresses.press(.enter, in: chat.window.window)
    #expect(await chat.window.becomes { box.text == "Make it\n" }, "\(box.text ?? "")")
    box.insertText("friendlier")
    #expect(chat.app.typing.endpoints.isEmpty, "Return sent the message")
    try KeyPresses.press(.enter, holding: .command, in: chat.window.window)
    #expect(await chat.goesOut())
    #expect(chat.app.typing.said.map(\.message.text) == ["Make it\nfriendlier"])
    #expect(await chat.window.becomes { box.text.isEmpty }, "the box keeps what was sent")
    #expect(await chat.reader.finds("Sending…") != nil, "\(chat.reader.labels)")
    #expect(await chat.reader.finds("Make it\nfriendlier") != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func keysPressedWhileAFileCoversTheChatNeitherSendNorChangeTheDraft() async throws {
    let chat = try await ShownChat()
    try await chat.write("half a thought")
    chat.app.send(.projects(.namedFileTapped(.scripted("/tmp/notes.txt", on: chat.app.paired.id))))
    let files = chat.app.mac.namedFiles
    try #require(await chat.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: 5, mtime: 0))))
    try #require(await chat.window.becomes { files.asks.count == 2 })
    files.answer(1, .success(.contents(Data("notes".utf8))))
    try #require(await chat.reader.finds("notes") != nil, "\(chat.reader.labels)")
    try KeyPresses.press(.enter, holding: .command, in: chat.window.window)
    let isSent = await chat.window.becomes(within: 1) { !chat.app.typing.endpoints.isEmpty }
    #expect(!isSent, "Command-Return sent the draft")
    try KeyPresses.press(.enter, in: chat.window.window)
    let box = try await chat.box()
    let isChanged = await chat.window.becomes(within: 1) { box.text != "half a thought" }
    #expect(!isChanged, "Return changed the draft to \(box.text ?? "nothing")")
    #expect(chat.app.state.projects.drafts.values.first == "half a thought")
    #expect(chat.app.state.projects.named != nil, "the file went away")

    chat.app.send(.projects(.named(.dismiss)))
    #expect(await chat.window.becomes { box.isFirstResponder }, "the box doesn't get the keyboard back")
    try KeyPresses.press(.enter, holding: .command, in: chat.window.window)
    #expect(await chat.goesOut())
    #expect(chat.app.typing.said.map(\.message.text) == ["half a thought"])
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingIsSentInTheMomentSomethingIsPresentedOverTheChat() async throws {
    let chat = try await ShownChat()
    try await chat.write("half a thought")
    let box = try await chat.box()
    try #require(await chat.window.becomes { box.send != nil })
    let root = try #require(chat.window.window.rootViewController)
    root.present(UIAlertController(title: "New", message: nil, preferredStyle: .alert), animated: false)
    box.send?()
    let isSent = await chat.window.becomes(within: 1) { !chat.app.typing.endpoints.isEmpty }
    #expect(!isSent, "the draft was sent")
    #expect(chat.app.state.projects.drafts.values.first == "half a thought")
  }

  @Test(.timeLimit(.minutes(1)))
  func aSentMessageBecomesTheConversationsOwnLine() async throws {
    let chat = try await ShownChat()
    try await chat.write("hello")
    try await chat.tap("Send")
    #expect(await chat.goesOut())
    #expect(await chat.reader.finds("Sending…") != nil)
    try chat.answer(.typedAndReturned)
    #expect(await chat.window.becomes(within: 1) { chat.reader.element("Sending…") == nil } == false)
    chat.app.mac.sendChat(.added(ChatPages.talk(2).saying(" hello ").page(3...3)))
    #expect(await chat.window.becomes { chat.reader.element("Sending…") == nil })
    #expect(chat.reader.all("hello").count == 1, "\(chat.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theBoxGrowsWithItsLinesUpToAPartOfTheScreen() async throws {
    let chat = try await ShownChat()
    let box = try await chat.box()
    let one = box.bounds.height
    try await chat.write("one\ntwo\nthree")
    #expect(await chat.window.becomes { box.bounds.height > one * 1.8 }, "\(box.bounds.height)")
    box.insertText(String(repeating: "\nmore", count: 40))
    #expect(await chat.window.becomes { box.contentSize.height > box.bounds.height })
    #expect(box.bounds.height < chat.window.window.bounds.height / 3)
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageInDoubtOffersToSendItAgainToLookAndToRemoveIt() async throws {
    let chat = try await ShownChat()
    try await chat.write("hello")
    try await chat.tap("Send")
    #expect(await chat.goesOut())
    chat.app.typing.end()
    #expect(await chat.reader.finds { $0.hasPrefix("May have arrived") } != nil, "\(chat.reader.labels)")
    #expect(await chat.reader.finds("Open Terminal") != nil)
    try await chat.tap("Send Again")
    #expect(await chat.goesOut())
    #expect(chat.app.typing.said.count == 2)
    chat.app.typing.end()
    try await chat.tap("Remove")
    #expect(await chat.window.becomes { chat.reader.element("hello") == nil })
  }
}

extension ChatSendRefusedTests {
  @Test(.timeLimit(.minutes(1)))
  func theReasonStandsOverTheBoxWithTheTerminalOneTapAway() async throws {
    let chat = try await ShownChat()
    try await chat.write("Yes, do it")
    try await chat.tap("Send")
    #expect(await chat.goesOut())
    try chat.answer(.notTyped(.waiting))
    let reason = try #require(
      await chat.reader.finds { $0.hasPrefix("Not sent: Claude is waiting") }, "\(chat.reader.labels)")
    let box = try await chat.box()
    #expect(await chat.window.becomes { box.text == "Yes, do it" })
    #expect(reason.accessibilityFrame.maxY <= box.frameInWindow.minY)
    try await chat.tap("Open Terminal")
    #expect(await chat.window.becomes { chat.app.mac.channels.count == 1 }, "the terminal isn't shown")
  }
}
