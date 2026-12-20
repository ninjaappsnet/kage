import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension TypingLockFeatureTests {
  enum Cover: CaseIterable {
    case files
    case pairing
    case forgetAlert
    case photoPicker
    case alertTheAppKnowsNothingAbout

    /// Apple's photo picker runs in a process of its own and doesn't close with Escape.
    var closesWithEscape: Bool { self != .photoPicker }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Cover.allCases)
  func keysPressedOverACoveredSessionReachWhatCoversItAndNeverTheSession(cover: Cover) async throws {
    let typing = try await HostedTyping()
    try typing.terminal().pasteboardText = { "pasted" }
    try typing.tapTerminal()
    try typing.press(.one)
    try #require(await typing.writes(["1"]))

    try await typing.cover(with: cover)
    try typing.press(.one)
    try typing.press(.enter)
    try typing.press(.letterV, holding: .command)
    try typing.press(.down)
    if cover.closesWithEscape {
      #expect(try await typing.isUncoveredByEscape(), "Escape didn't reach what covers the session")
    } else {
      try typing.press(.escape)
      typing.cover?.dismiss(animated: true)
      #expect(await typing.isUncovered())
    }
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    _ = await typing.window.becomes { typing.written.contains("2") }
    #expect(typing.written == ["1", "2"])
  }

  @Test(.timeLimit(.minutes(2)), arguments: [Cover.files, .alertTheAppKnowsNothingAbout])
  func keysPressedOverACoveredSessionNeverAskForFaceID(cover: Cover) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    await typing.phone.type(.lockTapped)
    try await typing.cover(with: cover)
    for key in [KeyPresses.Key.one, .enter, .down] { try typing.press(key) }
    #expect(await typing.staysSo { typing.phone.biometrics.asked == 1 })
    #expect(try await typing.isUncoveredByEscape())
    #expect(await typing.staysSo { typing.phone.biometrics.asked == 1 }, "a key meant for the cover asks afterwards")
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    #expect(await typing.window.becomes { typing.phone.biometrics.isAsking })
  }

  @Test(.timeLimit(.minutes(1)))
  func aWindowAnEarlierTestLeftWithAnAlertTakesNoKeysFromTheNextOne() async throws {
    try await AppWithMac.leaveWithAnAlertUnderAnOpenMenu()
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    try await typing.cover(with: .files)
    try typing.press(.down)
    #expect(try await typing.isUncoveredByEscape(), "Escape went to the window an earlier test left")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [Cover.files, .alertTheAppKnowsNothingAbout])
  func aComposedTextIsNotSentFromUnderACoverAndStaysInItsBar(cover: Cover) async throws {
    let typing = try await HostedTyping()
    let bar = try typing.composeBar()
    try #require(bar.becomeFirstResponder())
    try typing.press(.one)
    try #require(await typing.window.becomes { bar.text == "1" && bar.send != nil })

    try await typing.cover(with: cover)
    try typing.press(.two)
    try typing.press(.enter, holding: .command)
    #expect(try await typing.isUncoveredByEscape(), "Escape didn't reach what covers the session")
    #expect(await typing.window.becomes { bar.isFirstResponder })
    #expect(typing.written == [])
    #expect(bar.text == "1")
    try typing.press(.enter, holding: .command)
    #expect(await typing.writes(["1\r"]))
  }

  @Test(.timeLimit(.minutes(1)))
  func inputInTheMomentSomethingIsPresentedIsDropped() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let bar = try typing.composeBar()
    bar.insertText("draft")
    try #require(await typing.window.becomes { bar.send != nil })
    try typing.root.present(UIAlertController(title: "New", message: nil, preferredStyle: .alert), animated: false)
    try typing.terminal().insertText("1")
    try typing.terminal().paste(nil)
    bar.send?()
    #expect(typing.written == [])
    #expect(bar.text == "draft")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCoverThatGoesAwayGivesTheTerminalNoFocusItDidNotHave() async throws {
    let typing = try await HostedTyping()
    _ = try typing.terminal().resignFirstResponder()
    try await typing.cover(with: .alertTheAppKnowsNothingAbout)
    #expect(try await typing.isUncoveredByEscape())
    #expect(!typing.isTerminalFocused)
    #expect(typing.written == [])
    try typing.tapTerminal()
    try typing.press(.two)
    #expect(await typing.writes(["2"]))
  }

  @Test(.timeLimit(.minutes(1)))
  func aTappedTerminalKeepsTheKeyboardAndItsTabAndArrowsMoveNothingElse() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let keys: [(KeyPresses.Key, String)] = [
      (.one, "1"), (.tab, "<tab>"), (.down, "<down>"), (.escape, "<escape>"), (.enter, "<enter>"),
    ]
    for (count, key) in keys.enumerated() {
      try typing.press(key.0)
      #expect(await typing.writes(keys.prefix(count + 1).map(\.1)), "\(typing.written)")
    }
    #expect(typing.phone.state.projects.openTab == typing.phone.tab(.first))
    #expect(typing.isTerminalFocused)
  }

  @Test(.timeLimit(.minutes(1)))
  func keysPressedFasterThanTheAppTakesThemArriveInOrder() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    try typing.press(.tab)
    try #require(await typing.writes(["<tab>"]))
    for key in [KeyPresses.Key.one, .enter, .two, .down, .enter] { try typing.press(key) }
    _ = await typing.window.becomes { typing.written.count == 6 }
    #expect(typing.written == ["<tab>", "1", "<enter>", "2", "<down>", "<enter>"])
  }

  @Test(.timeLimit(.minutes(1)))
  func keysPressedOverTheSendMenuChooseInItAndItsChoiceIsSent() async throws {
    let typing = try await HostedTyping()
    let bar = try typing.composeBar()
    bar.insertText("draft")
    try #require(await typing.window.becomes { bar.send != nil })
    try typing.tapTerminal()
    try typing.openSendMenu()
    try #require(await typing.isCovered())
    try typing.press(.down)
    try typing.press(.enter)
    #expect(await typing.isUncovered())
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.tab)
    _ = await typing.window.becomes { typing.written.contains("<tab>") }
    #expect(typing.written == ["draft", "<tab>"])
  }

  @Test(.timeLimit(.minutes(2)))
  func keysPressedRightAfterAMenuWasClosedWhileItStillOpenedAllArrive() async throws {
    let typing = try await HostedTyping()
    let bar = try typing.composeBar()
    bar.insertText("draft")
    try #require(await typing.window.becomes { bar.send != nil })
    try typing.tapTerminal()
    var expected: [String] = []
    for delay in [0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.7] {
      try await typing.closeTheSendMenuWhileItOpens()
      if delay > 0 { _ = await typing.window.becomes(within: delay) { false } }
      try typing.press(.two)
      try typing.press(.enter)
      expected += ["2", "<enter>"]
      _ = await typing.window.becomes { typing.written.count >= expected.count }
      #expect(typing.written == expected, "pressed \(delay) s after the menu was gone")
      expected = typing.written
    }
    #expect(await typing.staysSo { typing.written == expected }, "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.one, .space])
  func aKeyHeldRightAfterAMenuWasClosedIsWrittenOnce(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    let bar = try typing.composeBar()
    bar.insertText("draft")
    try #require(await typing.window.becomes { bar.send != nil })
    let terminal = try typing.terminal()
    let clock = ManualClock()
    terminal.clock = clock
    try typing.tapTerminal()
    for _ in 1...20 {
      try await typing.closeTheSendMenuWhileItOpens()
      if terminal.inputDelegate == nil { break }
      _ = await typing.window.becomes(within: 1) { false }
    }
    try #require(terminal.inputDelegate == nil, "the text system was there at once, twenty times")
    let text = key == .one ? "1" : " "
    try KeyPresses.hold(key, in: typing.window.window)
    #expect(await typing.writes([text]))
    #expect(await typing.window.becomes { terminal.inputDelegate != nil })
    clock.advance(by: TerminalTypingView.repeatDelay)
    #expect(await typing.staysSo { typing.written == [text] }, "\(typing.written)")
    try KeyPresses.release(key, in: typing.window.window)
  }

  @Test(.timeLimit(.minutes(1)))
  func aCoverOverATabThatWentAwayDoesNotKeepTheNextOneFromBeingTypedInto() async throws {
    let typing = try await HostedTyping()
    try await typing.cover(with: .files)
    await typing.phone.show(.list)
    try #require(await typing.window.becomes { typing.window.first(TerminalTypingView.self) == nil })
    try #require(try await typing.isUncoveredByEscape())
    await typing.phone.show(.first)
    await typing.phone.after { typing.phone.typing.openAttach() }
    try #require(await typing.window.becomes { typing.window.first(TerminalTypingView.self) != nil })
    try typing.tapTerminal()
    try typing.press(.two)
    #expect(await typing.writes(["2"]))
  }

  @Test
  func whatIsTypedWhileTheSessionIsCoveredIsDroppedAndAPhotoIsStillPasted() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.coverChanged(true))
    #expect(phone.content.isReady)
    #expect(!phone.controls.input(.key(TerminalKey(.enter))))
    var draft = "kept"
    phone.controls.send(&draft, pressesReturn: true)
    #expect(draft == "kept")
    await phone.choosePhotos([ChosenImage { Data([0xFF, 0xD8, 0xFF]) }])
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.jpg")) }
    #expect(phone.typing.texts == ["/tmp/kage/device-1.jpg"])
    await phone.type(.coverChanged(false))
    #expect(phone.controls.input(.key(TerminalKey(.enter))))
    #expect(phone.typing.texts == ["/tmp/kage/device-1.jpg", "<enter>"])
  }
}

extension AppWithMac {
  fileprivate static func leaveWithAnAlertUnderAnOpenMenu() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    try #require(await app.connects())
    let forget = try #require(await reader.menuItem("Forget This Mac", inMenuOf: "Options for Studio"))
    forget.performWithSender(nil, target: nil)
    try #require(await reader.finds("Forget Studio?") != nil, "the alert never came up")
  }
}

extension HostedTyping {
  fileprivate func closeTheSendMenuWhileItOpens() async throws {
    try openSendMenu()
    try #require(await isCovered())
    try press(.escape)
    try #require(await window.becomes { self.cover == nil && self.isTerminalFocused })
  }

  fileprivate func openSendMenu() throws {
    let menu = try #require(
      window.window.all(UIButton.self).first { !$0.showsMenuAsPrimaryAction && $0.contextMenuInteraction != nil })
    menu.contextMenuInteraction?.perform(
      NSSelectorFromString("_presentMenuAtLocation:"), with: NSValue(cgPoint: .zero))
  }

  func cover(with cover: TypingLockFeatureTests.Cover) async throws {
    switch cover {
    case .files:
      phone.store.send(
        .projects(.filesTapped(FilesFeature.Worktree(mac: phone.studio.id, name: "main", path: "/app"))))
    case .pairing: phone.store.send(.projects(.addMacTapped))
    case .forgetAlert: phone.store.send(.projects(.forgetTapped(phone.studio.id)))
    case .photoPicker:
      try #require(await AccessibilityClient(window).finds("Send Photos")?.accessibilityActivate() == true)
    case .alertTheAppKnowsNothingAbout:
      let alert = UIAlertController(title: "Close this tab?", message: nil, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "Close Tab", style: .destructive))
      alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
      try root.present(alert, animated: true)
    }
    try #require(await isCovered())
  }
}
