import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// The search beside an open session, with real key events.
@MainActor
@Suite(
  .serialized, .onMainSerialExecutor,
  .enabled("the list is beside the session") { await UIDevice.current.userInterfaceIdiom == .pad })
struct SessionListSearchKeyboardTests {
  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.one, .enter])
  func withoutASearchTheSameKeyIsWritten(_ key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(key)
    #expect(await typing.window.becomes { typing.written.count == 1 }, "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aSearchIsNoCoverAndItsLettersNeverReachTheSession() async throws {
    let typing = try await HostedTyping()
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    let terminal = try typing.terminal()
    let field = try await typing.startSearch()
    for key in [KeyPresses.Key.one, .two, .enter, .space, .one, .delete] { try typing.press(key) }
    #expect(await typing.window.becomes { typing.search == "12 " }, "\(typing.search ?? "nil")")
    #expect(typing.phone.state.projects.sessionList.pages.isEmpty)
    let stays = await typing.staysSo {
      field.isFirstResponder && !Presentations.cover(terminal) && !typing.phone.typingState.isCovered
        && typing.written.isEmpty
    }
    #expect(stays, "covered \(Presentations.cover(terminal)) written \(typing.written)")
    #expect(typing.cover == nil)
    #expect(typing.phone.state.projects.openTab == typing.phone.tab(.first))
  }

  @Test(.timeLimit(.minutes(2)))
  func everyKeyRightAfterTheTapIsInTheFieldAndTheKeyboardStays() async throws {
    let typing = try await HostedTyping()
    let hides = Counted(UIResponder.keyboardWillHideNotification)
    for _ in 0..<3 {
      _ = try typing.terminal().becomeFirstResponder()
      try #require(await typing.window.becomes { typing.isTerminalFocused })
      let earlier = hides.count
      let field = try await typing.startSearch()
      for _ in 0..<4 {
        try typing.press(.one)
        try typing.press(.two)
      }
      #expect(await typing.window.becomes { typing.search == "12121212" }, "\(typing.search ?? "nil")")
      #expect(await typing.staysSo { field.isFirstResponder && typing.written.isEmpty }, "\(typing.written)")
      #expect(hides.count == earlier, "the keyboard went away and came back")
      try typing.press(.escape)
      try #require(await typing.window.becomes { typing.search == nil })
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func theFieldStaysInSightWhileTheListScrollsUnderIt() async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    var long = MacSnapshot.studio()
    long.repositories += (1...40).map { .made("p\($0)", [.made("w\($0)", [.made("s\($0)", .idle)])]) }
    await phone.refresh(studio: long)
    let list = try #require(typing.window.first(UICollectionView.self))
    try #require(await typing.window.becomes { list.contentSize.height > list.bounds.height + 600 })
    let field = try await typing.startSearch()
    try #require(await typing.window.becomes { typing.search == "" })
    let top = field.frameInWindow
    for offset in [300, 900, 40] as [CGFloat] {
      list.setContentOffset(CGPoint(x: 0, y: offset), animated: true)
      _ = await typing.window.becomes(within: 2) { abs(list.contentOffset.y - offset) < 1 }
      #expect(abs(field.frameInWindow.midY - top.midY) < 60, "it went from \(top) to \(field.frameInWindow)")
      #expect(typing.isTouched(field), "something covers it at \(offset)")
      #expect(field.isFirstResponder, "it lost the keyboard at \(offset)")
      try typing.press(.one)
    }
    #expect(await typing.window.becomes { typing.search == "111" }, "\(typing.search ?? "nil")")
    #expect(typing.written.isEmpty)

    field.text = ""
    field.insertText("p")
    try #require(await typing.window.becomes { list.contentSize.height > list.bounds.height + 600 })
    list.setContentOffset(CGPoint(x: 0, y: 500), animated: false)
    field.text = ""
    field.insertText("s")
    let isAtTop = await typing.window.becomes(within: 3) {
      typing.search == "s" && abs(list.contentOffset.y + list.adjustedContentInset.top) < 2
    }
    #expect(isAtTop, "what was found for \(typing.search ?? "nil") begins at \(list.contentOffset.y)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: Ending.allCases)
  private func theSearchEndsAndGivesUpTheKeyboard(_ ending: Ending) async throws {
    let typing = try await HostedTyping()
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    let reader = AccessibilityClient(typing.window)
    let field = try await typing.startSearch()
    try typing.press(.two)
    try #require(await typing.window.becomes { typing.search == "2" })
    switch ending {
    case .escape: try typing.press(.escape)
    case .cancel: #expect(reader.activate(try #require(await reader.finds("Cancel"), "\(reader.labels)")))
    case .lock: typing.enter(.background)
    }
    #expect(await typing.window.becomes { typing.search == nil && !field.isFirstResponder })
    #expect(field.text?.isEmpty != false)
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    guard ending != .lock else { return }
    #expect(typing.phone.state.projects.openTab == typing.phone.tab(.first))
    #expect(reader.element("Cancel") == nil)
    let again = try await typing.startSearch()
    #expect(again.text?.isEmpty != false)
    try typing.press(.one)
    #expect(await typing.window.becomes { typing.search == "1" })
  }

  private enum Ending: CaseIterable {
    case escape
    case cancel
    case lock
  }

  @Test(
    .timeLimit(.minutes(2)), arguments: [KeyPresses.Key.enter, .space, .two, .delete],
    [TypingPhone.Shown.second, .first])
  func aKeyHeldWhileAResultOpensWritesNothing(_ key: KeyPresses.Key, _ result: TypingPhone.Shown) async throws {
    let typing = try await HostedTyping()
    let (phone, window) = (typing.phone, typing.window)
    try #require(await window.becomes { typing.isTerminalFocused })
    let field = try await typing.startSearch()
    try KeyPresses.hold(key, in: window.window)
    _ = await window.becomes(within: 1) { false }
    try await typing.openResult(of: field, result == .first ? "claude" : "zsh")
    let session = phone.session(result)
    if result == .second {
      let view = phone.view(phone.studio)
      try #require(await window.becomes { view.channels.contains { $0.session == session } })
      await phone.after { view.send(.screen("second")) }
      try #require(await window.becomes { phone.typing.attach?.stage == .opening })
      await phone.after { phone.typing.openAttach() }
    }
    #expect(phone.state.projects.openTab == phone.tab(result))
    try #require(await window.becomes { phone.content.isReady && typing.isTerminalFocused }, "the keyboard is nowhere")
    #expect(await typing.staysSo { typing.written.isEmpty }, "held: \(typing.written)")
    let terminal = try typing.terminal()
    switch key {
    case .enter: terminal.insertText("\n")
    case .space: terminal.insertText(" ")
    case .two: terminal.insertText("2")
    default: terminal.deleteBackward()
    }
    #expect(await typing.staysSo { typing.written.isEmpty }, "repeated: \(typing.written)")
    try KeyPresses.release(key, in: window.window)
    #expect(await typing.staysSo { typing.written.isEmpty }, "let go: \(typing.written)")
    try typing.press(.one)
    #expect(await typing.writes(["1"]), "\(typing.written)")
    #expect(phone.typing.written.last?.session == session)
  }

  @Test(.timeLimit(.minutes(1)))
  func aTerminalWithoutTheKeyboardBeforeTheSearchIsNotGivenIt() async throws {
    let typing = try await HostedTyping()
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    _ = try typing.terminal().resignFirstResponder()
    let field = try await typing.startSearch()
    try await typing.openResult(of: field, "claude")
    #expect(await typing.staysSo { !typing.isTerminalFocused && !field.isFirstResponder })
    try typing.press(.one)
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func returnHeldInAChatWithADraftSendsNothingAndLeavesItAsItIs() async throws {
    let chat = try ChatSendPhone(isHosted: true)
    let device = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = try ShownWindow(
      AppInScene(store: chat.phone.store, scene: AppWithMac.Scene(.active)),
      size: device.effectiveGeometry.coordinateSpace.bounds.size)
    window.window.makeKeyAndVisible()
    try #require(await window.becomes { chat.phone.biometrics.isAsking })
    await chat.phone.after { chat.phone.biometrics.succeed() }
    await chat.connectViews()
    await chat.open(chat.tab, showing: ChatPages.talk(2).page(1...2))
    try #require(await window.becomes { window.first(ComposeTextView.self) != nil })
    let box = try #require(window.first(ComposeTextView.self))
    try #require(box.becomeFirstResponder())
    box.insertText("A draft")
    try #require(await window.becomes { chat.box == "A draft" })

    let field = try await window.startSearch()
    try KeyPresses.hold(.enter, in: window.window)
    _ = await window.becomes(within: 1) { false }
    try await window.openResult(of: field, "claude")
    #expect(chat.state.openTab == chat.tab)
    #expect(await window.becomes { !field.isFirstResponder && chat.state.sessionList.search == nil })
    let isLeftAlone = !(await window.becomes(within: 2) { box.isFirstResponder || chat.box != "A draft" })
    #expect(isLeftAlone, "\(chat.box)")
    try KeyPresses.release(.enter, in: window.window)
    try KeyPresses.press(.one, in: window.window)
    _ = await window.becomes(within: 1) { false }
    #expect(box.text == "A draft" && chat.box == "A draft", "\(chat.box)")
    #expect(chat.messages.isEmpty && chat.said.isEmpty && chat.typing.written.isEmpty)
  }
}

@MainActor
private final class Counted {
  private(set) var count = 0
  private var watch: (any NSObjectProtocol)?

  init(_ name: Notification.Name) {
    watch = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
      MainActor.assumeIsolated { self?.count += 1 }
    }
  }

  nonisolated deinit { MainActor.assumeIsolated { watch.map(NotificationCenter.default.removeObserver) } }
}

extension HostedTyping {
  fileprivate var search: String? { phone.state.projects.sessionList.search }

  fileprivate func startSearch() async throws -> UISearchTextField { try await window.startSearch() }

  fileprivate func openResult(of field: UISearchTextField, _ title: String) async throws {
    try await window.openResult(of: field, title)
  }

  fileprivate func isTouched(_ field: UISearchTextField) -> Bool { window.isTouched(field) }
}

extension ShownWindow {
  fileprivate func isTouched(_ field: UISearchTextField) -> Bool {
    let frame = field.frameInWindow
    return window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)?.isDescendant(of: field) == true
  }

  /// A finger on the middle of the field reaches it, and does there what a tap does.
  fileprivate func startSearch() async throws -> UISearchTextField {
    let isThere = await becomes { self.first(UISearchTextField.self).map(self.isTouched) == true }
    let field = try #require(first(UISearchTextField.self), "there is no search")
    try #require(isThere, "a tap at \(field.frameInWindow) doesn't reach the search")
    try #require(field.becomeFirstResponder())
    return field
  }

  /// Types the title over what is in the field, and taps what was found.
  fileprivate func openResult(of field: UISearchTextField, _ title: String) async throws {
    let reader = AccessibilityClient(self)
    field.text = ""
    field.insertText(title)
    let row = try #require(await reader.finds { $0.contains(title + ", ") }, "\(reader.labels)")
    try #require(reader.activate(row))
  }
}
