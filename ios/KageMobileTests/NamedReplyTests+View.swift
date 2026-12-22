import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// A file Claude named, open over its chat as the device shows it.
@MainActor
private struct ShownFile {
  let chat: ShownChat

  init(_ path: String = "/tmp/out", _ words: String = "", isFolder: Bool = false, beside: Bool = true) async throws {
    var talk = ChatPages.talk(2)
    talk.names = [2: [path]]
    chat = try await ShownChat(showing: talk.page(1...2))
    if beside, let scene = chat.window.window.windowScene {
      chat.window.window.frame = scene.effectiveGeometry.coordinateSpace.bounds
    }
    if !words.isEmpty { try await chat.write(words) }
    app.send(.projects(.namedFileTapped(.scripted(path, on: app.paired.id, entry: ChatPages.id(row: 2)))))
    try #require(await window.becomes { sheet?.view.window != nil && sheet?.isBeingPresented == false })
    try #require(await window.becomes { files.asks.count == 1 })
    files.answer(
      0, .success(.info(RemoteFileStatResult(kind: isFolder ? .dir : .file, size: isFolder ? 0 : 5, mtime: 0))))
    try #require(await window.becomes { files.asks.count == 2 })
    if isFolder {
      files.list(1, "my pic.txt", "other.txt")
    } else {
      files.answer(1, .success(.contents(Data("notes".utf8))))
    }
    try #require(await reader.finds { $0.hasPrefix(isFolder ? "other.txt" : "notes") } != nil, "\(reader.labels)")
  }

  var app: AppWithMac { chat.app }
  var window: ShownWindow { chat.window }
  var reader: AccessibilityClient { chat.reader }
  var files: ScriptedFiles { app.mac.namedFiles }
  var draft: String { app.state.projects.drafts.values.first ?? "" }
  var isOpen: Bool { app.state.projects.named != nil }

  var sheet: UIViewController? { window.window.rootViewController?.presentedViewController }

  /// The one over the file; the chat's own lies under it.
  func box() async throws -> ComposeTextView {
    try #require(await window.becomes { sheet?.view.first(ComposeTextView.self) != nil }, "the file has no box")
    return try #require(sheet?.view.first(ComposeTextView.self))
  }

  func chatsBox() throws -> ComposeTextView {
    let boxes = window.window.all(ComposeTextView.self)
    return try #require(boxes.first { box in sheet.map { !box.isDescendant(of: $0.view) } ?? true })
  }

  func tap(_ label: String) async throws {
    try #require(await window.becomes { button(label) != nil }, "no \(label) over the file: \(labels)")
    let button = try #require(button(label))
    try #require(await window.becomes { !button.accessibilityTraits.contains(.notEnabled) }, "\(label) is off")
    try #require(button.accessibilityActivate())
  }

  var labels: [String] {
    sheet.map { AccessibilityClient.elements(in: $0.view).compactMap(\.accessibilityLabel) } ?? []
  }

  func says(_ words: String) async -> Bool { await window.becomes { labels.contains { $0.contains(words) } } }

  private func button(_ label: String) -> NSObject? {
    sheet.flatMap { AccessibilityClient.elements(in: $0.view).first { $0.accessibilityLabel == label } }
  }
}

extension NamedReplyTests {
  @Test(.timeLimit(.minutes(1)))
  func theFileHasTheChatsBoxWithTheSameTextAndTheSameState() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "half a thought")
    let box = try await file.box()
    #expect(await file.window.becomes { box.text == "half a thought" }, "\(box.text ?? "")")
    try #require(box.becomeFirstResponder())
    box.insertText(" and more")
    #expect(await file.window.becomes { file.draft == "half a thought and more" })
    try await file.tap("Send")
    #expect(await file.chat.goesOut())
    #expect(file.app.typing.said.map(\.message.text) == ["half a thought and more"])
    #expect(file.app.typing.said.first?.message.conversation == "first")
    #expect(await file.says("Sending…"), "\(file.labels)")
    #expect(file.isOpen)
    file.app.typing.end()
    #expect(await file.says("May have arrived"), "\(file.labels)")
    try await file.tap("Send Again")
    #expect(await file.chat.goesOut())
    try file.chat.answer(.notTyped(.toolsKeepComing))
    #expect(await file.says("Claude started one tool after another"), "\(file.labels)")
    #expect(await file.window.becomes { box.text == "half a thought and more" })
    try await file.tap("Done")
    try #require(await file.window.becomes { file.sheet == nil })
    #expect(try file.chatsBox().text == "half a thought and more")
    #expect(await file.reader.finds { $0.hasPrefix("Not sent: Claude started one tool") } != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func goingFromFileToFileKeepsTheTextTheCursorAndTheKeyboard() async throws {
    let file = try await ShownFile("/tmp/out", "The left one", isFolder: true)
    let box = try await file.box()
    try #require(box.becomeFirstResponder())
    box.selectedRange = NSRange(location: 4, length: 0)
    file.app.send(
      .projects(
        .named(
          .presented(.pathChanged([FilesFeature.Place(path: "/tmp/out/other.txt", name: "other.txt", kind: .file)])))))
    try #require(await file.window.becomes { file.files.asks.count == 3 })
    file.files.answer(2, .success(.info(RemoteFileStatResult(kind: .file, size: 5, mtime: 0))))
    try #require(await file.window.becomes { file.files.asks.count == 4 })
    file.files.answer(3, .success(.contents(Data("words".utf8))))
    #expect(await file.says("words"))
    #expect(try await file.box() === box, "the box is another one")
    #expect(box.isFirstResponder && box.selectedRange == NSRange(location: 4, length: 0))
    box.insertText("very ")
    #expect(await file.window.becomes { file.draft == "The very left one" })
    file.app.send(.projects(.named(.presented(.pathChanged([])))))
    #expect(await file.says("other.txt"))
    #expect(box.text == "The very left one" && box.isFirstResponder)
  }

  @Test(.timeLimit(.minutes(1)))
  func whereTheChatHasNoBoxTheFileHasNone() async throws {
    let file = try await ShownFile("/tmp/notes.txt")
    _ = try await file.box()
    file.app.mac.sendChat(.unreadable)
    #expect(await file.window.becomes { file.sheet?.view.first(ComposeTextView.self) == nil })
    #expect(try !file.window.window.all(ComposeTextView.self).contains(where: { $0.window != nil }))
    #expect(file.isOpen)
  }

  @Test(.timeLimit(.minutes(1)))
  func filesOfAProjectHaveNoBox() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    try #require(await app.connects(answering: .withClaude()))
    app.browseFiles()
    try #require(await app.window.becomes { app.mac.files.asks.count == 1 })
    app.mac.files.list(0, "notes.txt")
    try #require(await reader.finds { $0.hasPrefix("notes.txt") } != nil)
    #expect(app.window.first(ComposeTextView.self) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func whileClaudeAsksTheFileSaysSoWithOneTapBackAndNothingIsAnsweredThere() async throws {
    let file = try await ShownFile("/tmp/notes.txt")
    try #require(await file.window.becomes { !file.app.mac.requests.isEmpty })
    #expect(!file.labels.contains { $0.contains("Claude asks") })
    file.app.mac.list(ClaudeRequestList(requests: [AnswerSamples.request(1, AnswerSamples.colour)], waiting: nil))
    #expect(await file.says("Claude asks you something"), "\(file.labels)")
    #expect(!file.labels.contains { $0.contains("Red") || $0 == "Send to Claude" }, "\(file.labels)")
    try await file.tap("Show Chat")
    #expect(await file.window.becomes { file.sheet == nil && !file.isOpen })
    #expect(await file.reader.finds { $0.hasPrefix("Red") } != nil, "\(file.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func whatOnlyTheTerminalCanAnswerIsToldOverTheFileToo() async throws {
    let file = try await ShownFile("/tmp/notes.txt")
    try #require(await file.window.becomes { !file.app.mac.requests.isEmpty })
    file.app.mac.list(ClaudeRequestList(requests: [], waiting: ClaudeWaiting(kind: .permission, words: "Bash")))
    #expect(await file.says("Claude asks you something"), "\(file.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func openTerminalInANoticeOverAFileClosesTheFileAndShowsTheTerminal() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "Yes, do it")
    try await file.tap("Send")
    #expect(await file.chat.goesOut())
    try file.chat.answer(.notTyped(.waiting))
    #expect(await file.says("Not sent: Claude is waiting"), "\(file.labels)")
    try await file.tap("Open Terminal")
    #expect(await file.window.becomes { file.sheet == nil && !file.isOpen }, "the file is still open")
    #expect(await file.window.becomes { file.app.mac.channels.count == 1 }, "the terminal isn't shown")
    #expect(file.draft == "Yes, do it")
  }

  @Test(.timeLimit(.minutes(1)))
  func anotherConversationIsToldBeforeAnybodyTapsSend() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "Yes, that one")
    file.app.mac.sendChat(.opened(ChatPages.talk(2, conversation: "second").page(1...2)))
    #expect(await file.says("The conversation changed since this file was opened"), "\(file.labels)")
    let box = try await file.box()
    try #require(box.becomeFirstResponder())
    try KeyPresses.press(.enter, holding: .command, in: file.window.window)
    #expect(await !file.window.becomes(within: 1) { !file.app.typing.endpoints.isEmpty }, "it was sent")
    #expect(file.draft == "Yes, that one")
    try await file.tap("Show Chat")
    #expect(await file.window.becomes { file.sheet == nil })
  }
}

extension NamedReplyTests {
  enum Cover: CaseIterable {
    case alert
    case appCover
  }

  @Test(.timeLimit(.minutes(1)), arguments: Cover.allCases)
  func whileSomethingCoversTheFileNeitherBoxTakesAKeyOrSends(_ cover: Cover) async throws {
    let file = try await ShownFile("/tmp/notes.txt", "half a thought")
    let box = try await file.box()
    try #require(box.becomeFirstResponder())
    try KeyPresses.press(.one, in: file.window.window)
    try #require(
      await file.window.becomes { box.text == "half a thought1" }, "the box takes no keys: \(box.text ?? "")")
    switch cover {
    case .alert:
      let alert = UIAlertController(title: "New", message: nil, preferredStyle: .alert)
      try #require(file.sheet).present(alert, animated: false)
    case .appCover: file.app.enter(.inactive)
    }
    try #require(await file.window.becomes { !box.isFirstResponder }, "the box keeps the keyboard")
    let presses: [(KeyPresses.Key, KeyPresses.Key?)] = [(.two, nil), (.enter, .command), (.enter, nil)]
    for (key, modifier) in presses {
      try KeyPresses.press(key, holding: modifier, in: file.window.window)
    }
    let chatsBox = try file.chatsBox()
    let isChanged = await file.window.becomes(within: 1) {
      file.draft != "half a thought1" || !file.app.typing.endpoints.isEmpty || chatsBox.isFirstResponder
    }
    #expect(!isChanged, "\(file.draft), \(file.app.typing.endpoints.count) connections")
    switch cover {
    case .alert: try #require(file.sheet).dismiss(animated: false)
    case .appCover: file.app.enter(.active)
    }
    #expect(await file.window.becomes { box.isFirstResponder }, "the file's box doesn't get the keyboard back")
    try KeyPresses.press(.two, in: file.window.window)
    #expect(await file.window.becomes { file.draft == "half a thought12" }, "\(file.draft)")
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingIsSentInTheMomentSomethingIsPresentedOverTheFile() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "half a thought")
    let box = try await file.box()
    try #require(await file.window.becomes { box.send != nil })
    try #require(file.sheet)
      .present(UIAlertController(title: "New", message: nil, preferredStyle: .alert), animated: false)
    box.send?()
    try file.chatsBox().send?()
    #expect(await !file.window.becomes(within: 1) { !file.app.typing.endpoints.isEmpty }, "the draft was sent")
    #expect(file.draft == "half a thought")
  }

  @Test(.timeLimit(.minutes(1)))
  func theChatUnderAFileStaysCoveredWhateverTheFilesBoxSees() async throws {
    let file = try await ShownFile("/tmp/notes.txt")
    _ = try await file.box()
    #expect(await file.window.becomes { file.app.state.projects.chatStart.look?.isCovered == true })
    let isCalledUncovered = await file.window.becomes(within: 1) {
      file.app.state.projects.chatStart.look?.isCovered == false
    }
    #expect(!isCalledUncovered, "the file's box answers for the chat's")
    try await file.tap("Done")
    #expect(await file.window.becomes { file.app.state.projects.chatStart.look?.isCovered == false })
  }

}

extension NamedReplyTests {
  @Test(.timeLimit(.minutes(1)))
  func oneTapPutsThePathOfTheOpenFileWhereTheCursorIs() async throws {
    let file = try await ShownFile("/tmp/out", "Make  bigger", isFolder: true)
    let box = try await file.box()
    #expect(file.draft == "Make  bigger", "a path was put in without a tap")
    try #require(box.becomeFirstResponder())
    box.selectedRange = NSRange(location: 5, length: 0)
    file.app.send(
      .projects(
        .named(
          .presented(.pathChanged([FilesFeature.Place(path: "/tmp/out/my pic.txt", name: "my pic.txt", kind: .file)]))))
    )
    #expect(await !file.window.becomes(within: 0.5) { file.draft != "Make  bigger" })
    try await file.tap("Insert Path")
    #expect(await file.window.becomes { file.draft == "Make `/tmp/out/my pic.txt`  bigger" }, "\(file.draft)")
    #expect(!file.draft.contains("@"))
    file.app.send(.projects(.named(.presented(.pathChanged([])))))
    try await file.tap("Insert Path")
    #expect(
      await file.window.becomes { file.draft == "Make `/tmp/out/my pic.txt` /tmp/out  bigger" }, "\(file.draft)")
  }

  @Test(.timeLimit(.minutes(1)))
  func thePathGoesAfterTheWordsWhenNobodyTouchedTheBoxAndIsSentByOneTap() async throws {
    let file = try await ShownFile("/tmp/pic.txt", "Look at")
    let box = try await file.box()
    try #require(!box.isFirstResponder)
    try await file.tap("Insert Path")
    #expect(await file.window.becomes { file.draft == "Look at /tmp/pic.txt " }, "\(file.draft)")
    try await file.tap("Send")
    #expect(await file.chat.goesOut())
    #expect(file.app.typing.said.map(\.message.text) == ["Look at /tmp/pic.txt "])
  }

  @Test(.timeLimit(.minutes(1)))
  func wordsThatAreSelectedStayWhenThePathIsPutIn() async throws {
    let file = try await ShownFile("/tmp/pic.txt", "Look at this")
    let box = try await file.box()
    try #require(box.becomeFirstResponder())
    box.selectedRange = NSRange(location: 0, length: 4)
    try await file.tap("Insert Path")
    #expect(await file.window.becomes { file.draft == "Look /tmp/pic.txt  at this" }, "\(file.draft)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aPathNoMessageCanHoldIsNotOffered() async throws {
    let file = try await ShownFile("/tmp/a.txt:12")
    let button = try #require(await file.reader.finds("Insert Path"), "\(file.labels)")
    #expect(await file.window.becomes { button.accessibilityTraits.contains(.notEnabled) })
    let reason = "The path can't be inserted, because Claude could read this name as something else."
    #expect(await file.says(reason), "\(file.labels)")
    #expect(button.accessibilityHint == reason, "\(button.accessibilityHint ?? "no hint")")
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageSaysThatItIsSentOnlyOnceTheConversationShowsIt() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "hello")
    let box = try await file.box()
    try await file.tap("Send")
    #expect(await file.chat.goesOut())
    try file.chat.answer(.typedAndReturned)
    #expect(await !file.window.becomes(within: 1) { file.labels.contains("Sent") }, "it says so before it is there")
    #expect(await file.says("Sending…"), "\(file.labels)")
    file.app.mac.sendChat(.added(ChatPages.talk(2).saying("hello").page(3...3)))
    #expect(await file.window.becomes { file.labels.contains("Sent") }, "\(file.labels)")
    #expect(!file.labels.contains("Sending…"))
    box.insertText("and")
    #expect(await file.window.becomes { !file.labels.contains("Sent") }, "it stays over the next message")
  }

  @Test(.timeLimit(.minutes(1)))
  func whatComesBackOrIsInDoubtIsNeverCalledSent() async throws {
    let file = try await ShownFile("/tmp/notes.txt", "hello")
    try await file.tap("Send")
    #expect(await file.chat.goesOut())
    file.app.typing.end()
    #expect(await file.says("May have arrived"), "\(file.labels)")
    #expect(!file.labels.contains("Sent"))
    try await file.tap("Send Again")
    #expect(await file.chat.goesOut())
    try file.chat.answer(.notTyped(.waiting))
    #expect(await file.says("Not sent"), "\(file.labels)")
    #expect(!file.labels.contains("Sent"))
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
  func theBoxCoversNothingOfTheFileAndLeavesItRoom(_ size: UIContentSizeCategory) async throws {
    let file = try await ShownFile("/tmp/notes.txt", String(repeating: "Some more words. ", count: 20))
    file.window.window.traitOverrides.preferredContentSizeCategory = size
    file.app.mac.list(ClaudeRequestList(requests: [], waiting: ClaudeWaiting(kind: .permission, words: "Bash")))
    try #require(await file.says("Claude asks you something"))
    let box = try await file.box()
    try #require(box.becomeFirstResponder())
    _ = await file.window.becomes(within: 1.5) { false }
    let text = try #require(
      file.sheet.flatMap { sheet in
        AccessibilityClient.elements(in: sheet.view).first { $0.accessibilityLabel == "notes" }
      })
    let scroll = try #require(
      file.sheet?.view.all(UIScrollView.self).first { !($0 is UITextView) && $0.bounds.height > 0 })
    let asks = try #require(
      file.sheet.flatMap { sheet in
        AccessibilityClient.elements(in: sheet.view).first { $0.accessibilityLabel?.contains("Claude asks") == true }
      })
    let bottom = scroll.frameInWindow.maxY - scroll.adjustedContentInset.bottom
    #expect(bottom <= asks.accessibilityFrame.minY + 1, "\(scroll.frameInWindow) \(asks.accessibilityFrame)")
    #expect(text.accessibilityFrame.minY < bottom)
    let room = bottom - scroll.frameInWindow.minY - scroll.adjustedContentInset.top
    #expect(room > 90, "only \(room) points are left of the file")
  }
}
