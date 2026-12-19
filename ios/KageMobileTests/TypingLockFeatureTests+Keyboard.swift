import Foundation
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension TypingLockFeatureTests {
  enum Interruption: CaseIterable {
    case anotherTab
    case replacedSession
    case goingAwayAndComingBack
    case cover
  }

  private static let one = HardwareKey(usage: .keyboard1, unmodified: "1", modifiers: [])
  private static let two = HardwareKey(usage: .keyboard2, unmodified: "2", modifiers: [])
  private static let oneAndTwo = [
    TypingInput.key(TerminalKey(.character("1"), position: .keyboard1)),
    .key(TerminalKey(.character("2"), position: .keyboard2)),
  ]
  private static let enter = HardwareKey(usage: .keyboardReturnOrEnter, unmodified: "\r", modifiers: [])

  private func interrupt(_ typing: HostedTyping, by interruption: Interruption) async throws {
    let phone = typing.phone
    switch interruption {
    case .anotherTab:
      await phone.show(.second)
      await phone.after { phone.typing.openAttach() }
    case .replacedSession: await phone.replaceFirstSession()
    case .goingAwayAndComingBack:
      await phone.show(.list)
      try #require(await typing.window.becomes { typing.window.first(TerminalTypingView.self) == nil })
      await phone.show(.first)
      await phone.after { phone.typing.openAttach() }
    case .cover:
      try await typing.cover(with: .alertTheAppKnowsNothingAbout)
      typing.cover?.dismiss(animated: false)
      try #require(await typing.isUncovered())
    }
    try #require(phone.content.isReady)
  }

  @Test(.timeLimit(.minutes(2)), arguments: Interruption.allCases)
  func aKeyThatWaitsForTheTextBeforeItIsForgottenAfter(_ interruption: Interruption) async throws {
    let typing = try await HostedTyping()
    let (terminal, clock) = (try typing.terminal(), ManualClock())
    terminal.clock = clock
    try typing.tapTerminal()
    #expect(!terminal.pressed(Self.two))
    #expect(terminal.pressed(Self.enter) && terminal.released(Self.enter))
    for _ in ["the character", "the repeat", "both"] { try #require(await clock.hasSleeper()) }
    try await interrupt(typing, by: interruption)
    clock.advance(by: TerminalTypingView.longestWaitForText)
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [Interruption.anotherTab, .replacedSession])
  func textThatArrivesLateOrIsStillComposedStaysOutOfTheNextSession(_ interruption: Interruption) async throws {
    let typing = try await HostedTyping()
    let terminal = try typing.terminal()
    try typing.tapTerminal()
    terminal.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
    try await interrupt(typing, by: interruption)
    terminal.insertText("\u{4F60}")
    #expect(typing.written == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aCharacterWhoseTextComesAfterItsSessionWasReplacedIsDropped() async throws {
    let typing = try await HostedTyping()
    let terminal = try typing.terminal()
    terminal.clock = ManualClock()
    try typing.tapTerminal()
    #expect(!terminal.pressed(Self.two))
    try await interrupt(typing, by: .replacedSession)
    terminal.insertText("2")
    #expect(typing.written == [])
    terminal.insertText("2")
    #expect(typing.written == ["2"])
  }

  @Test(.timeLimit(.minutes(2)), arguments: Interruption.allCases)
  func aHeldKeyStopsRepeatingAfter(_ interruption: Interruption) async throws {
    let typing = try await HostedTyping()
    let (terminal, clock) = (try typing.terminal(), ManualClock())
    terminal.clock = clock
    try typing.tapTerminal()
    #expect(terminal.pressed(Self.enter))
    try #require(await clock.hasSleeper())
    try await interrupt(typing, by: interruption)
    clock.advance(by: TerminalTypingView.repeatDelay)
    #expect(await typing.staysSo { typing.written == ["<enter>"] }, "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aKeyWaitingInAViewThatLeavesTheWindowIsForgotten() async throws {
    let window = try ShownWindow(Color.clear)
    let (typing, clock) = (TypedInto(), ManualClock())
    typing.view.clock = clock
    window.window.addSubview(typing.view)
    #expect(!typing.view.pressed(Self.two))
    #expect(typing.view.pressed(Self.enter))
    for _ in ["the character", "the repeat", "both"] { try #require(await clock.hasSleeper()) }
    #expect(typing.view.released(Self.enter))
    typing.view.removeFromSuperview()
    window.window.addSubview(typing.view)
    clock.advance(by: .seconds(5))
    let isWritten = await window.becomes(within: 0.5) { !typing.inputs.isEmpty }
    #expect(!isWritten, "\(typing.inputs)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.down, .space, .minus, .delete])
  func aKeyHeldWhileItsSessionIsReplacedGoesOnInNeither(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    try KeyPresses.hold(key, in: typing.window.window)
    try #require(await typing.window.becomes { typing.written.count > 2 }, "\(key) doesn't repeat")
    await typing.phone.replaceFirstSession()
    let old = typing.written
    try #require(typing.phone.content.isReady)
    #expect(await typing.staysSo { typing.written == old }, "\(typing.written)")
    try KeyPresses.release(key, in: typing.window.window)
    try typing.press(.two)
    #expect(await typing.writes(old + ["2"]), "\(typing.written)")
    #expect(typing.phone.typing.written.last?.session == TypingPhone.replacedSession)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.enter, .space, .delete])
  func aKeyHeldInAFieldThatGoesAwayDoesNotGoOnInTheSession(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let (sheet, field) = (UIViewController(), UITextView(frame: CGRect(x: 20, y: 80, width: 200, height: 200)))
    sheet.view.addSubview(field)
    try typing.root.present(sheet, animated: true)
    try #require(await typing.isCovered())
    try #require(field.becomeFirstResponder())
    field.insertText("a long name")
    let length = field.text.count
    try KeyPresses.hold(key, in: typing.window.window)
    try #require(await typing.window.becomes { abs(field.text.count - length) > 2 }, "\(key) doesn't repeat")
    sheet.dismiss(animated: true)
    #expect(await typing.isUncovered())
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try KeyPresses.release(key, in: typing.window.window)
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try typing.terminal().insertText("\n")
    #expect(typing.written == ["<enter>"], "the keyboard on the screen types as before")
    try typing.press(.two)
    #expect(await typing.writes(["<enter>", "2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.enter, .space, .delete])
  func aLateRepeatOfTheKeyBeforeIsNotTakenForTheNextOne(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    let terminal = try typing.terminal()
    try typing.tapTerminal()
    try typing.press(key)
    try #require(await typing.window.becomes { typing.written.count == 1 })
    let before = typing.written
    try KeyPresses.hold(.two, in: typing.window.window)
    #expect(await typing.writes(before + ["2"]), "\(typing.written)")
    switch key {
    case .enter: terminal.insertText("\n")
    case .space: terminal.insertText(" ")
    default: terminal.deleteBackward()
    }
    #expect(typing.written == before + ["2"])
    try KeyPresses.release(.two, in: typing.window.window)
    try typing.press(.one)
    #expect(await typing.writes(before + ["2", "1"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCharacterIsLeftToTheTextSystemWhenThereIsOne() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let terminal = try typing.terminal()
    try #require(await typing.window.becomes { terminal.inputDelegate != nil })
    try KeyPresses.hold(.one, in: typing.window.window)
    #expect(await typing.writes(["1"]))
    #expect(await typing.staysSo { typing.written == ["1"] }, "UIKit doesn't repeat a digit, the terminal does")
    try KeyPresses.release(.one, in: typing.window.window)
  }

  @Test(.timeLimit(.minutes(1)))
  func keysAreWatchedBeforeThereIsATerminal() async throws {
    let app = try AppWithMac()
    #expect(await app.window.becomes { app.window.window.gestureRecognizers?.contains { $0 is KeyPressWatch } == true })
    #expect(app.window.first(TerminalTypingView.self) == nil)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [KeyPresses.Key.keyboardF5, .keyboardApplication, .keypadNumLock, .keyboardInsert, .keyboardClear])
  func charactersAndReturnsStayInOrderAfterAKeyThatWritesNothing(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    for key in [key, .one, .enter, .two, .enter] { try typing.press(key) }
    #expect(await typing.writes(["1", "<enter>", "2", "<enter>"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aRepeatMayStillFollowAKeyJustLetGoOf() async throws {
    let shown = try ShownWindow(Color.clear)
    shown.window.makeKeyAndVisible()
    let watch = KeyPressWatch.on(shown.window)
    #expect(watch === KeyPressWatch.on(shown.window))
    #expect(!watch.lastMayWrite())
    try KeyPresses.hold(.enter, in: shown.window)
    try #require(await shown.becomes { watch.presses == 1 })
    let press = try #require(watch.last)
    #expect(watch.lastMayWrite(at: press.timestamp + 60))
    try KeyPresses.press(.command, in: shown.window)
    try KeyPresses.release(.enter, in: shown.window)
    try #require(await shown.becomes { press.phase == .ended })
    #expect(watch.presses == 1 && watch.last === press)
    #expect(watch.lastMayWrite(at: press.timestamp + 0.05))
    #expect(!watch.lastMayWrite(at: press.timestamp + 0.2))
    try KeyPresses.press(.enter, in: shown.window)
    #expect(await shown.becomes { watch.presses == 2 }, "the same key pressed again wasn't counted")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.enter, .space, .delete])
  func aKeyHeldUnderTheAppLockDoesNotGoOnInTheSession(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let window = typing.window.window
    let cover = try #require(
      window.windowScene?.windows.lazy.compactMap { $0 as? CoverWindow }.first { $0.covered === window })
    let watch = KeyPressWatch.on(window)
    typing.enter(.inactive)
    try #require(await typing.window.becomes { cover.isKeyWindow })
    let before = watch.presses
    try KeyPresses.hold(key, in: cover)
    #expect(await typing.window.becomes { watch.presses == before + 1 }, "nobody saw the key go down")
    typing.enter(.active)
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    switch key {
    case .enter: try typing.terminal().insertText("\n")
    case .space: try typing.terminal().insertText(" ")
    default: try typing.terminal().deleteBackward()
    }
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try KeyPresses.release(key, in: window)
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCharacterThatComesAfterItsWaitWasOverIsStillWritten() async throws {
    let shown = try ShownWindow(Color.clear)
    shown.window.makeKeyAndVisible()
    let (typing, clock) = (TypedInto(), ManualClock())
    typing.view.clock = clock
    shown.window.addSubview(typing.view)
    let watch = KeyPressWatch.on(shown.window)
    for (number, (press, key)) in [(KeyPresses.Key.one, Self.one), (.two, Self.two)].enumerated() {
      try KeyPresses.hold(press, in: shown.window)
      try #require(await shown.becomes { watch.presses == number + 1 })
      #expect(!typing.view.pressed(key))
      try #require(await clock.hasSleeper())
    }
    clock.advance(by: TerminalTypingView.longestWaitForText)
    #expect(await shown.becomes { !typing.view.isWaitingForText })
    for text in ["1", "2"] { typing.view.insertText(text) }
    #expect(typing.inputs == Self.oneAndTwo)
    typing.view.insertText("1")
    #expect(typing.inputs.count == 2, "a late repeat of the key before")
    for key in [KeyPresses.Key.one, .two] { try KeyPresses.release(key, in: shown.window) }
  }

  @Test(.timeLimit(.minutes(1)))
  func everyCharacterThatComesLateIsWrittenWhereItWasPressed() async throws {
    let shown = try ShownWindow(Color.clear)
    shown.window.makeKeyAndVisible()
    let (typing, clock) = (TypedInto(), ManualClock())
    typing.view.clock = clock
    shown.window.addSubview(typing.view)
    let watch = KeyPressWatch.on(shown.window)
    var later: [TypingInput] = []
    for (number, (press, key)) in [(KeyPresses.Key.one, Self.one), (.two, Self.two)].enumerated() {
      try KeyPresses.press(press, in: shown.window)
      try #require(await shown.becomes { watch.presses == number + 1 })
      #expect(!typing.view.pressed(key))
      try #require(await clock.hasSleeper())
      clock.advance(by: TerminalTypingView.longestWaitForText)
      #expect(await shown.becomes { !typing.view.isWaitingForText })
      typing.view.press = {
        TypingPress { input, _ in
          later.append(input)
          return true
        }
      }
    }
    for text in ["1", "2"] { typing.view.insertText(text) }
    #expect(typing.inputs == [Self.oneAndTwo[0]])
    #expect(later == [Self.oneAndTwo[1]])
  }

  enum KeyWindow: CaseIterable {
    case anotherFromBeforeTheCover
    case anotherDuringTheCover
    case theCoveredOne
  }

  @Test(.timeLimit(.minutes(1)), arguments: KeyWindow.allCases)
  func theCoverKeepsTheKeysWhateverBecomesKey(_ key: KeyWindow) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let window = typing.window.window
    let scene = try #require(window.windowScene)
    let cover = try #require(scene.windows.lazy.compactMap { $0 as? CoverWindow }.first { $0.covered === window })
    let other = UIWindow(windowScene: scene)
    other.windowLevel = .alert + 2
    other.rootViewController = UIViewController()
    if key == .anotherFromBeforeTheCover { other.makeKeyAndVisible() }
    typing.enter(.inactive)
    try #require(await typing.window.becomes { !cover.isHidden })
    if key == .anotherDuringTheCover { other.makeKeyAndVisible() }
    if key == .theCoveredOne { window.makeKey() }
    other.isHidden = true
    other.windowScene = nil
    #expect(await typing.window.becomes(within: 1) { cover.isKeyWindow }, "the cover lost the keys")
    for key in [KeyPresses.Key.enter, .down, .enter, .one, .escape, .delete] { try typing.press(key) }
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    #expect(typing.phone.state.projects.openTab == typing.phone.tab(.first), "the hidden list took the keys")
    typing.enter(.active)
    #expect(await typing.window.becomes { window.isKeyWindow && typing.isTerminalFocused })
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test
  func twoCoversLeaveTheKeysToOneOfThemUntilBothAreGone() throws {
    let shown = [try ShownWindow(Color.clear), try ShownWindow(Color.clear)]
    let covers = try shown.map {
      CoverWindow(
        over: $0.window, in: try #require($0.window.windowScene), showing: UIViewController())
    }
    for cover in covers { cover.cover(true) }
    shown[0].window.makeKey()
    #expect(covers.filter(\.isKeyWindow).count == 1)
    covers[1].cover(false)
    #expect(covers[0].isKeyWindow)
    covers[0].cover(false)
    #expect(shown[0].window.isKeyWindow)
  }

  @Test(.timeLimit(.minutes(1)))
  func noKeyReachesTheSessionUnderTheAppLock() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    let covers = { typing.window.window.windowScene?.windows.compactMap { $0 as? CoverWindow } ?? [] }
    typing.enter(.inactive)
    try #require(
      await typing.window.becomes { covers().contains { $0.covered === typing.window.window && !$0.isHidden } })
    for key in [KeyPresses.Key.enter, .down, .enter, .one, .escape, .delete] { try typing.press(key) }
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    #expect(typing.phone.state.projects.openTab == typing.phone.tab(.first), "the hidden list took the keys")
    typing.enter(.active)
    #expect(await typing.window.becomes { typing.window.window.isKeyWindow })
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aHardwareKeyboardTypesIntoAnOpenedTabWithoutATapOrAnUnlock() async throws {
    let typing = try await HostedTyping(opened: false)
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try await typing.open()
    try typing.press(.one)
    try typing.press(.enter)
    #expect(await typing.writes(["1", "<enter>"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionOpenedUnderACoverGetsTheKeyboardOnceItIsGone() async throws {
    let typing = try await HostedTyping(opened: false)
    try await typing.cover(with: .alertTheAppKnowsNothingAbout)
    try await typing.open()
    #expect(await typing.staysSo { !typing.isTerminalFocused })
    try typing.press(.one)
    #expect(try await typing.isUncoveredByEscape(), "Escape didn't reach what covers the session")
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func unlockingLeavesTheKeyboardToATextThatIsBeingWritten() async throws {
    let typing = try await HostedTyping()
    let bar = try typing.composeBar()
    try #require(bar.becomeFirstResponder())
    try typing.press(.one)
    try #require(await typing.window.becomes { bar.text == "1" })
    await typing.phone.type(.lockTapped)
    await typing.phone.after { typing.phone.typing.end() }
    #expect(await AccessibilityClient(typing.window).finds("Unlock Typing") != nil)
    #expect(await typing.staysSo { bar.isFirstResponder && bar.text == "1" }, "locking took the text")
    await typing.phone.unlock()
    try #require(typing.phone.content.isReady)
    #expect(await typing.staysSo { bar.isFirstResponder && !typing.isTerminalFocused })
  }

  @Test(.timeLimit(.minutes(2)), arguments: [KeyPresses.Key.one, .enter, .down, .delete])
  func theNextKeyAfterALockAsksForFaceIDOnceHoweverLongItIsHeld(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    try typing.tapTerminal()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    try #require(await typing.window.becomes { typing.window.first(TerminalTypingView.self)?.isTypingOn == false })
    #expect(typing.isTerminalFocused, "the next key has nowhere to go")
    try KeyPresses.hold(key, in: typing.window.window)
    #expect(await typing.window.becomes { phone.biometrics.isAsking }, "\(key) asks for nothing")
    #expect(await typing.staysSo { phone.biometrics.asked == 2 })
    await phone.after { phone.biometrics.fail(.cancelled) }
    #expect(await typing.staysSo { phone.biometrics.asked == 2 }, "a key that is held asks again")
    try KeyPresses.release(key, in: typing.window.window)
    #expect(typing.written == [])

    try typing.press(key)
    #expect(await typing.window.becomes { phone.biometrics.isAsking })
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    try #require(phone.content.isReady)
    #expect(await typing.staysSo { typing.written == [] }, "\(typing.written)")
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [KeyPresses.Key.down, .space, .delete])
  func aKeyHeldWhileTheConnectionDropsDoesNotDialAgain(key: KeyPresses.Key) async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    try typing.tapTerminal()
    try KeyPresses.hold(key, in: typing.window.window)
    try #require(await typing.window.becomes { typing.written.count > 2 }, "\(key) doesn't repeat")
    await phone.after { phone.typing.end() }
    #expect(await typing.staysSo { phone.content.rest == .paused && phone.typing.endpoints.count == 1 })
    try KeyPresses.release(key, in: typing.window.window)
    let written = typing.written
    try typing.press(key)
    #expect(await typing.window.becomes { phone.typing.endpoints.count == 2 }, "the next key doesn't resume typing")
    #expect(typing.written == written)
  }

  @Test(.timeLimit(.minutes(1)))
  func openingAnotherTabWhileUnlockedLetsAHardwareKeyboardTypeThere() async throws {
    let typing = try await HostedTyping()
    let first = try typing.terminal()
    await typing.phone.show(.second)
    await typing.phone.after { typing.phone.typing.openAttach() }
    try #require(
      await typing.window.becomes { typing.window.first(TerminalTypingView.self).map { $0 !== first } ?? false })
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
    #expect(typing.phone.typing.written.last?.session == typing.phone.session(.second))
  }

  @Test(
    .enabled("the list of Macs is beside the session") { await UIDevice.current.userInterfaceIdiom == .pad },
    .timeLimit(.minutes(1)))
  func theReturnThatOpensATabNeverReachesIt() async throws {
    let typing = try await HostedTyping()
    try #require(await typing.window.becomes { typing.isTerminalFocused })
    _ = try typing.terminal().resignFirstResponder()
    try #require(await typing.window.becomes { typing.isListFocused })
    try typing.press(.down)
    try KeyPresses.hold(.enter, in: typing.window.window)
    try #require(await typing.window.becomes { typing.phone.state.projects.openTab != typing.phone.tab(.first) })
    let tab = typing.phone.state.projects.openTab
    let opened = try #require([TypingPhone.Shown.second, .mini].first { typing.phone.tab($0) == tab })
    let (mac, session) = (typing.phone.view(typing.phone.mac(opened)), typing.phone.session(opened))
    try #require(await typing.window.becomes { mac.channels.contains { $0.session == session } })
    await typing.phone.after { mac.send(.screen("question")) }
    try #require(await typing.window.becomes { typing.phone.typing.attach?.stage == .opening })
    await typing.phone.after { typing.phone.typing.openAttach() }
    try #require(await typing.window.becomes { typing.phone.content.isReady && typing.isTerminalFocused })
    try typing.terminal().insertText("\n")
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try KeyPresses.release(.enter, in: typing.window.window)
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theTerminalTakesTheKeyboardOnceTheDeviceReportsOne() throws {
    let window = try ShownWindow(Color.clear)
    window.window.makeKeyAndVisible()
    let terminal = TypedInto().view
    window.window.addSubview(terminal)
    var isReported = false
    let keyboard = TypingKeyboard(hasHardwareKeyboard: { isReported })
    keyboard.terminal = terminal
    keyboard.offerToTerminal()
    keyboard.look()
    #expect(!terminal.isFirstResponder)
    isReported = true
    keyboard.look()
    #expect(terminal.isFirstResponder)
    _ = terminal.resignFirstResponder()
    keyboard.look()
    #expect(!terminal.isFirstResponder, "taken once")
  }

  enum Unfocused: CaseIterable {
    case noHardwareKeyboard
    case composeBarHasIt
    case anotherFieldHasIt
  }

  @Test(.timeLimit(.minutes(1)), arguments: [nil] + Unfocused.allCases.map(Optional.some))
  func theTerminalTakesTheKeyboardUnless(_ reason: Unfocused?) throws {
    let window = try ShownWindow(Color.clear)
    window.window.makeKeyAndVisible()
    let (terminal, bar, field) = (TypedInto().view, UITextView(), UITextField())
    for view in [terminal, bar, field] { window.window.addSubview(view) }
    let keyboard = TypingKeyboard(hasHardwareKeyboard: { reason != .noHardwareKeyboard })
    (keyboard.terminal, keyboard.composeBar) = (terminal, bar)
    if reason == .composeBarHasIt { try #require(bar.becomeFirstResponder()) }
    if reason == .anotherFieldHasIt { try #require(field.becomeFirstResponder()) }
    keyboard.offerToTerminal()
    keyboard.look()
    #expect(terminal.isFirstResponder == (reason == nil))
    #expect(bar.isFirstResponder == (reason == .composeBarHasIt))
    #expect(field.isFirstResponder == (reason == .anotherFieldHasIt))
  }

  enum Over: CaseIterable {
    case optionsOfAMac
    case popover
  }

  @Test(
    .enabled("the list of Macs is beside the session") { await UIDevice.current.userInterfaceIdiom == .pad },
    .timeLimit(.minutes(2)), arguments: Over.allCases)
  func returnAndEscapeGoToWhatIsOpenBesideTheSession(_ over: Over) async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    try typing.press(.one)
    try #require(await typing.writes(["1"]))
    switch over {
    case .optionsOfAMac: try await typing.openOptions()
    case .popover: try await typing.openPopover()
    }
    #expect(await typing.window.becomes { !typing.isTerminalFocused })
    if over == .popover { try typing.press(.enter) }
    for key in [KeyPresses.Key.one, .escape] { try typing.press(key) }
    #expect(await typing.isUncovered(), "Escape didn't reach it")
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    try typing.press(.two)
    _ = await typing.window.becomes { typing.written.contains("2") }
    #expect(typing.written == ["1", "2"])
  }

  @Test(
    .enabled("the list of Macs is beside the session") { await UIDevice.current.userInterfaceIdiom == .pad },
    .timeLimit(.minutes(1)))
  func returnChoosesInTheOptionsOfAMac() async throws {
    let typing = try await HostedTyping()
    try typing.tapTerminal()
    try await typing.openOptions()
    try typing.press(.down)
    try typing.press(.enter)
    #expect(await typing.window.becomes { typing.phone.state.projects.alert != nil })
    #expect(typing.written == [])
  }
}

extension HostedTyping {
  fileprivate func openOptions() async throws {
    try #require(await AccessibilityClient(window).finds("Options for Studio")?.accessibilityActivate() == true)
    try #require(await isCovered())
    try #require(await staysSo { cover != nil })
  }

  fileprivate func openPopover() async throws {
    let (root, beside) = (try root, UIHostingController(rootView: WithPopover()))
    root.addChild(beside)
    beside.view.frame = CGRect(x: 100, y: 300, width: 20, height: 20)
    root.view.addSubview(beside.view)
    beside.didMove(toParent: root)
    try #require(await isCovered())
    try #require(cover?.modalPresentationStyle == .popover)
  }
}

private struct WithPopover: View {
  @State private var isOpen = false

  var body: some View {
    Color.clear
      .popover(isPresented: $isOpen) { Button("Choose") {}.padding() }
      .onAppear { isOpen = true }
  }
}
