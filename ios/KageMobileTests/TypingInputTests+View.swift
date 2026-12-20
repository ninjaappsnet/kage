import SwiftUI
import Testing
import UIKit.UIGestureRecognizerSubclass

@testable import KageMobileKit

extension TypingInputTests {
  struct Press: CustomTestStringConvertible, Sendable {
    var name: String
    var usage: UIKeyboardHIDUsage
    var unmodified: String
    var characters: String?
    var modifiers: UIKeyModifierFlags = []
    var shifted: String?
    var key: TerminalKey?

    var testDescription: String { name }
    var hardware: HardwareKey {
      var key = HardwareKey(usage: usage, unmodified: unmodified, modifiers: modifiers)
      key.characters = characters ?? unmodified
      key.shifted = shifted
      return key
    }
  }

  static let presses = [
    Press(name: "Return", usage: .keyboardReturnOrEnter, unmodified: "\r", key: TerminalKey(.enter)),
    Press(name: "Enter", usage: .keypadEnter, unmodified: "\r", key: TerminalKey(.keypadEnter)),
    Press(
      name: "Shift-Return", usage: .keyboardReturnOrEnter, unmodified: "\r", modifiers: .shift,
      key: TerminalKey(.enter, .shift)),
    Press(name: "Tab", usage: .keyboardTab, unmodified: "\t", key: TerminalKey(.tab)),
    Press(
      name: "Shift-Tab", usage: .keyboardTab, unmodified: "\t", modifiers: .shift, key: TerminalKey(.tab, .shift)),
    Press(
      name: "Esc", usage: .keyboardEscape, unmodified: UIKeyCommand.inputEscape, key: TerminalKey(.escape)),
    Press(
      name: "Command-Period, which iOS reports as Esc", usage: .keyboardPeriod, unmodified: UIKeyCommand.inputEscape,
      key: TerminalKey(.escape)),
    Press(name: "Delete", usage: .keyboardDeleteOrBackspace, unmodified: "\u{8}", key: TerminalKey(.delete)),
    Press(
      name: "Option-Delete", usage: .keyboardDeleteOrBackspace, unmodified: "\u{8}", modifiers: .alternate,
      key: TerminalKey(.delete, .option)),
    Press(
      name: "Forward Delete", usage: .keyboardDeleteForward, unmodified: "\u{7F}", key: TerminalKey(.forwardDelete)),
    Press(name: "Up", usage: .keyboardUpArrow, unmodified: UIKeyCommand.inputUpArrow, key: TerminalKey(.up)),
    Press(name: "Down", usage: .keyboardDownArrow, unmodified: UIKeyCommand.inputDownArrow, key: TerminalKey(.down)),
    Press(
      name: "Option-Left", usage: .keyboardLeftArrow, unmodified: UIKeyCommand.inputLeftArrow,
      modifiers: [.alternate, .numericPad], key: TerminalKey(.left, .option)),
    Press(
      name: "Control-Right", usage: .keyboardRightArrow, unmodified: UIKeyCommand.inputRightArrow,
      modifiers: .control, key: TerminalKey(.right, .control)),
    Press(name: "Home", usage: .keyboardHome, unmodified: UIKeyCommand.inputHome, key: TerminalKey(.home)),
    Press(name: "End", usage: .keyboardEnd, unmodified: UIKeyCommand.inputEnd, key: TerminalKey(.end)),
    Press(name: "Page Up", usage: .keyboardPageUp, unmodified: UIKeyCommand.inputPageUp, key: TerminalKey(.pageUp)),
    Press(
      name: "Page Down", usage: .keyboardPageDown, unmodified: UIKeyCommand.inputPageDown,
      key: TerminalKey(.pageDown)),
    Press(
      name: "Control-C", usage: .keyboardC, unmodified: "c", modifiers: .control,
      key: TerminalKey(.character("c"), .control, position: .keyboardC)),
    Press(
      name: "Control-C with caps lock", usage: .keyboardC, unmodified: "c", modifiers: [.control, .alphaShift],
      key: TerminalKey(.character("c"), [.control, .capsLock], position: .keyboardC)),
    Press(
      name: "Control-C on a Russian layout", usage: .keyboardC, unmodified: "\u{441}", modifiers: .control,
      key: TerminalKey(.character("\u{441}"), .control, position: .keyboardC)),
    Press(
      name: "Control-Space", usage: .keyboardSpacebar, unmodified: " ", modifiers: .control,
      key: TerminalKey(.character(" "), .control, position: .keyboardSpacebar)),
    Press(
      name: "Control-Underscore", usage: .keyboardHyphen, unmodified: "-", characters: "\u{1F}",
      modifiers: [.control, .shift],
      key: TerminalKey(.character("-"), [.control, .shift], shifted: "_", position: .keyboardHyphen)),
    Press(
      name: "Control-Shift-7 on a German layout", usage: .keyboard7, unmodified: "7", characters: "/",
      modifiers: [.control, .shift],
      key: TerminalKey(.character("7"), [.control, .shift], shifted: "/", position: .keyboard7)),
    Press(
      name: "Control-Shift-1 on a U.S. layout, which writes 1", usage: .keyboard1, unmodified: "1", characters: "1",
      modifiers: [.control, .shift], shifted: "!",
      key: TerminalKey(.character("1"), [.control, .shift], position: .keyboard1)),
    Press(
      name: "Control-Shift-# on a German layout, after Shift-# wrote '", usage: .keyboardNonUSPound, unmodified: "#",
      characters: "\u{1E}", modifiers: [.control, .shift], shifted: "'",
      key: TerminalKey(.character("#"), [.control, .shift], shifted: "'", position: .keyboardNonUSPound)),
    Press(
      name: "Option-E, a dead key elsewhere", usage: .keyboardE, unmodified: "e", modifiers: .alternate,
      key: TerminalKey(.character("e"), .option, position: .keyboardE)),
    Press(
      name: "Option-Shift-Period", usage: .keyboardPeriod, unmodified: ".", modifiers: [.alternate, .shift],
      key: TerminalKey(.character("."), [.option, .shift], shifted: ">", position: .keyboardPeriod)),
    Press(
      name: "Option-Shift-7 on a German layout, after Shift-7 wrote /", usage: .keyboard7, unmodified: "7",
      characters: "\\", modifiers: [.alternate, .shift], shifted: "/",
      key: TerminalKey(.character("7"), [.option, .shift], shifted: "/", position: .keyboard7)),
    Press(
      name: "Option-Shift-ß on a German layout, after Shift-ß wrote ?", usage: .keyboardHyphen, unmodified: "\u{DF}",
      characters: "\u{2D9}", modifiers: [.alternate, .shift], shifted: "?",
      key: TerminalKey(.character("\u{DF}"), [.option, .shift], shifted: "?", position: .keyboardHyphen)),
    Press(
      name: "Option-Shift-B on a Dvorak layout", usage: .keyboardN, unmodified: "b", modifiers: [.alternate, .shift],
      key: TerminalKey(.character("b"), [.option, .shift], shifted: "B", position: .keyboardN)),
    Press(name: "A, which the text system types", usage: .keyboardA, unmodified: "a"),
    Press(name: "Shift-A, which the text system types", usage: .keyboardA, unmodified: "a", modifiers: .shift),
    Press(name: "Control on its own", usage: .keyboardLeftControl, unmodified: "", modifiers: .control),
    Press(name: "Command-V", usage: .keyboardV, unmodified: "v", modifiers: .command),
    Press(
      name: "Command-Left", usage: .keyboardLeftArrow, unmodified: UIKeyCommand.inputLeftArrow, modifiers: .command),
  ]

  @Test(arguments: presses) @MainActor
  func aHardwareKeyIsSentOnce(_ press: Press) throws {
    let typing = TypedInto()
    #expect(TerminalKey(press.hardware) == press.key)
    #expect(typing.view.pressed(press.hardware) == (press.key != nil))
    #expect(typing.inputs == [press.key].compactMap { $0.map(TypingInput.key) })
    #expect(typing.view.released(press.hardware) == (press.key != nil))
    #expect(!typing.view.released(press.hardware))
  }

  @Test @MainActor
  func aHeldKeyRepeatsUntilItIsReleased() async throws {
    let clock = ManualClock()
    let typing = TypedInto(clock: clock)
    let left = HardwareKey(usage: .keyboardLeftArrow, unmodified: UIKeyCommand.inputLeftArrow, modifiers: [])
    #expect(typing.view.pressed(left))
    try #require(await clock.hasSleeper())
    clock.advance(by: TerminalTypingView.repeatDelay - .milliseconds(1))
    #expect(typing.inputs.count == 1)
    clock.advance(by: .milliseconds(1))
    try #require(await clock.hasSleeper())
    #expect(typing.inputs == Array(repeating: .key(TerminalKey(.left)), count: 2))
    clock.advance(by: TerminalTypingView.repeatInterval)
    try #require(await clock.hasSleeper())
    #expect(typing.inputs.count == 3)
    #expect(typing.view.released(left))
    #expect(clock.advance(by: .seconds(5)) == 0)
    #expect(typing.inputs.count == 3)

    #expect(typing.view.pressed(left))
    try #require(await clock.hasSleeper())
    typing.view.isTypingOn = false
    #expect(clock.advance(by: .seconds(5)) == 0, "a key held while typing locked")
    #expect(typing.inputs.count == 4)
  }

  @Test(arguments: [(UIKeyboardHIDUsage.keyboardReturnOrEnter, TerminalKey.Code.enter), (.keypadEnter, .keypadEnter)])
  @MainActor
  func aKeyPressedAfterACharacterIsSentAfterItThoughTheTextSystemTakesItsTime(
    usage: UIKeyboardHIDUsage, code: TerminalKey.Code
  ) {
    let typing = TypedInto()
    let one = HardwareKey(usage: .keyboard1, unmodified: "1", modifiers: [])
    let enter = HardwareKey(usage: usage, unmodified: "\r", modifiers: [])
    #expect(!typing.view.pressed(one))
    #expect(typing.view.pressed(enter))
    #expect(!typing.view.pressed(one))
    #expect(typing.view.pressed(enter))
    #expect(typing.inputs.isEmpty, "Return overtakes the character before it")
    typing.view.insertText("")
    #expect(typing.inputs.isEmpty, "an empty text is taken for the character")
    let typed = [TypingInput.key(TerminalKey(.character("1"), position: .keyboard1)), .key(TerminalKey(code))]
    typing.view.insertText("1")
    #expect(typing.inputs == typed)
    typing.view.insertText("1")
    #expect(typing.inputs == typed + typed)

    #expect(!typing.view.pressed(one))
    #expect(typing.view.pressed(enter))
    typing.view.isTypingOn = false
    typing.view.isTypingOn = true
    typing.view.insertText("1")
    #expect(typing.inputs == typed + typed + [.key(.typed("1"))], "a key pressed before typing locked is kept")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func everyKeyWaitsForTheCharactersBeforeItAtMostATenthOfASecondFromItsOwnPress() async throws {
    let window = try ShownWindow(Color.clear)
    let (typing, clock) = (TypedInto(), ManualClock())
    typing.view.clock = clock
    window.window.addSubview(typing.view)
    let step = Duration.milliseconds(30)
    let two = HardwareKey(usage: .keyboard2, unmodified: "2", modifiers: [])
    let enter = HardwareKey(usage: .keyboardReturnOrEnter, unmodified: "\r", modifiers: [])
    let down = HardwareKey(usage: .keyboardDownArrow, unmodified: UIKeyCommand.inputDownArrow, modifiers: [])
    #expect(!typing.view.pressed(two))
    try #require(await clock.hasSleeper())
    clock.advance(by: TerminalTypingView.longestWaitForText - .milliseconds(10))
    #expect(typing.view.pressed(enter) && typing.view.released(enter))
    for _ in ["the key", "its repeat"] { try #require(await clock.hasSleeper()) }
    clock.advance(by: .milliseconds(10))
    let goesEarly = await window.becomes(within: 0.5) { !typing.inputs.isEmpty }
    #expect(!goesEarly, "Return goes before its own tenth of a second is over")
    clock.advance(by: .milliseconds(20))
    for number in 1...3 {
      if number > 1 { clock.advance(by: step) }
      #expect(typing.view.pressed(down) && typing.view.released(down))
      for _ in ["the key", "its repeat"] { try #require(await clock.hasSleeper()) }
    }
    #expect(typing.inputs.isEmpty)
    clock.advance(by: .milliseconds(10))
    let sent = [TypingInput.key(TerminalKey(.enter))] + Array(repeating: .key(TerminalKey(.down)), count: 3)
    #expect(await window.becomes { typing.inputs == sent }, "\(typing.inputs)")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func aKeyPressedAfterACharacterThatNeverComesIsSentAllTheSame() async throws {
    let clock = ManualClock()
    let typing = TypedInto(clock: clock)
    let (sent, send) = AsyncStream<TypingInput>.makeStream()
    typing.view.press = {
      TypingPress { input, _ in
        send.yield(input)
        return true
      }
    }
    let escape = HardwareKey(usage: .keyboardEscape, unmodified: UIKeyCommand.inputEscape, modifiers: [])
    #expect(!typing.view.pressed(HardwareKey(usage: .keyboardGraveAccentAndTilde, unmodified: "`", modifiers: [])))
    #expect(typing.view.pressed(escape) && typing.view.released(escape))
    for _ in ["the character", "the repeat", "both"] { try #require(await clock.hasSleeper()) }
    clock.advance(by: TerminalTypingView.longestWaitForText)
    for await input in sent.prefix(1) { #expect(input == .key(TerminalKey(.escape))) }
  }

  @Test @MainActor
  func whatTheTextSystemTypesIsSent() {
    let typing = TypedInto()
    for text in ["a", "A", "\u{4F60}", "two words", "\n", "\t", "one\ntwo", ""] { typing.view.insertText(text) }
    typing.view.deleteBackward()
    #expect(
      typing.inputs == [
        .key(TerminalKey(.character("a"))), .key(TerminalKey(.character("a"), .shift, shifted: "A")),
        .key(TerminalKey(.character("\u{4F60}"))), .key(TerminalKey(.text("two words"))), .key(TerminalKey(.enter)),
        .key(TerminalKey(.tab)), .paste("one\ntwo", pressesReturn: false), .key(TerminalKey(.delete)),
      ])
    #expect(typing.view.hasText)
  }

  @Test @MainActor
  func thereIsAlwaysSomethingToDeleteSoAHeldDeleteKeyRepeats() throws {
    let view = TypedInto().view
    for _ in 0..<3 {
      let caret = try #require(view.selectedTextRange?.start)
      let before = try #require(view.position(from: caret, offset: -1))
      #expect(view.textRange(from: before, to: caret).flatMap(view.text)?.isEmpty == false)
      view.deleteBackward()
    }
  }

  @Test @MainActor
  func composedTextIsSentOnlyWhenItIsCommitted() throws {
    let typing = TypedInto()
    let view = typing.view
    for text in ["n", "ni", "nih"] { view.setMarkedText(text, selectedRange: NSRange(location: text.count, length: 0)) }
    #expect(typing.inputs.isEmpty)
    #expect(view.composing.text == "nih" && !view.composing.isHidden)
    let marked = try #require(view.markedTextRange)
    #expect(view.text(in: marked) == "nih")
    #expect(view.offset(from: marked.start, to: marked.end) == 3)
    #expect(!view.pressed(HardwareKey(usage: .keyboardReturnOrEnter, unmodified: "\r", modifiers: [])))
    view.insertText("\u{4F60}\u{597D}")
    #expect(typing.inputs == [.key(TerminalKey(.text("\u{4F60}\u{597D}")))])
    #expect(view.markedTextRange == nil && view.composing.isHidden)

    view.setMarkedText("\u{306B}", selectedRange: NSRange(location: 1, length: 0))
    view.unmarkText()
    view.unmarkText()
    #expect(typing.inputs.dropFirst() == [.key(TerminalKey(.character("\u{306B}")))])

    view.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText(nil, selectedRange: NSRange())
    view.unmarkText()
    view.setMarkedText("y", selectedRange: NSRange(location: 1, length: 0))
    view.isTypingOn = false
    #expect(view.composing.isHidden)
    view.isTypingOn = true
    view.unmarkText()
    #expect(typing.inputs.count == 2, "cancelled or locked away")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func aKeyPressedWhileLockedIsHandedOnOnceSoThatItAsksForFaceIDAndIsThenForgotten() {
    let clock = ManualClock()
    let typing = TypedInto(clock: clock)
    typing.view.isTypingOn = false
    typing.accepts = false
    #expect(typing.view.canBecomeFirstResponder)
    let tab = HardwareKey(usage: .keyboardTab, unmodified: "\t", modifiers: [])
    #expect(typing.view.pressed(tab))
    #expect(typing.tries == [false])
    #expect(clock.advance(by: .seconds(5)) == 0, "a key that wasn't taken repeats")
    #expect(typing.view.released(tab))
    typing.view.insertText("a")
    typing.view.pasteboardText = { "pasted" }
    #expect(typing.view.canPerformAction(#selector(UIResponder.paste(_:)), withSender: nil))
    typing.view.paste(nil)
    #expect(typing.tries == [false, false, false])
    typing.accepts = true
    typing.view.isTypingOn = true
    #expect(typing.inputs.isEmpty && !typing.view.isWaitingForText)
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func whatAHeldKeyWritesAfterItsPressIsTold() async throws {
    let clock = ManualClock()
    let typing = TypedInto(clock: clock)
    let down = HardwareKey(usage: .keyboardDownArrow, unmodified: UIKeyCommand.inputDownArrow, modifiers: [])
    #expect(typing.view.pressed(down))
    try #require(await clock.hasSleeper())
    clock.advance(by: TerminalTypingView.repeatDelay)
    try #require(await clock.hasSleeper())
    #expect(typing.tries == [false, true])
    #expect(typing.view.released(down))

    for _ in 0..<3 { typing.view.deleteBackward() }
    #expect(typing.tries == [false, true, false, true, true], "Delete held on the keyboard on the screen")
  }

  @Test @MainActor
  func pastingIntoTheTerminalPastesTheText() {
    let typing = TypedInto()
    typing.view.pasteboardText = { "one\ntwo" }
    #expect(typing.view.canPerformAction(#selector(UIResponder.paste(_:)), withSender: nil))
    typing.view.paste(nil)
    typing.view.pasteboardText = { nil }
    typing.view.paste(nil)
    #expect(typing.inputs == [.paste("one\ntwo", pressesReturn: false)])
  }

  @Test @MainActor
  func theKeyboardChangesNothingThatIsTyped() {
    let view = TypedInto().view
    #expect(view.autocorrectionType == .no && view.autocapitalizationType == .none)
    #expect(view.smartQuotesType == .no && view.smartDashesType == .no && view.smartInsertDeleteType == .no)
    #expect(view.spellCheckingType == .no && view.inlinePredictionType == .no)
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func theBarSaysWhyTypingIsOffBeforeAKeyIsLostAndOffersTheWayBack() async throws {
    let shown = try ShownTyping(TypingContent(lock: .locked), hasHardwareKeyboard: false)
    let reader = AccessibilityClient(shown.window)
    let idle = "The app wasn't used for 5 minutes."
    let closed = "The Mac closed the typing connection."
    let off = "Typing is off for this device on Studio."
    let states = [
      OffBar(TypingContent(lock: .locked), says: ["Typing is locked."], offers: "Unlock Typing"),
      OffBar(TypingContent(lock: .locked, reason: idle), says: ["Typing is locked.", idle], offers: "Unlock Typing"),
      OffBar(
        TypingContent(lock: .unlocked, rest: .paused, reason: closed), says: ["Typing is paused.", closed],
        offers: "Resume Typing"),
      OffBar(TypingContent(lock: .unlocked, rest: .refused, reason: off), says: [off], offers: "Try Again"),
    ]
    let offers = Set(states.map(\.offers))
    for (count, state) in states.enumerated() {
      shown.model.content = state.content
      let button = try #require(await reader.finds(state.offers), "\(reader.labels)")
      for text in state.says {
        #expect(await shown.window.becomes { reader.labels.contains { $0.contains(text) } }, "\(reader.labels)")
      }
      for other in offers where other != state.offers { #expect(reader.element(other) == nil) }
      #expect(reader.element("Return") == nil && reader.element("Send Photos") == nil, "\(reader.labels)")
      #expect(button.accessibilityActivate())
      #expect(shown.model.begins == count + 1)
    }
    shown.model.draft = "not sent yet"
    #expect(await reader.finds("Send Photos") != nil, "the draft is hidden")
    shown.model.draft = ""
    shown.model.content = TypingContent(lock: .unlocked)
    #expect(await reader.finds("Return") != nil)
    #expect(offers.allSatisfy { reader.element($0) == nil })
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func aLongRefusalHasTheWholeWidthAndEveryButtonOfTheBarIsInSight() async throws {
    let refused = "Typing is off for this device on Studio. To allow it, open Kage on that Mac and choose Settings."
    let shown = try ShownTyping(
      TypingContent(lock: .unlocked, rest: .refused, reason: refused), hasHardwareKeyboard: false)
    let reader = AccessibilityClient(shown.window)
    let again = try #require(await reader.finds("Try Again"), "\(reader.labels)")
    let text = try #require(reader.element(refused))
    let width = shown.window.window.bounds.width
    if width < 500 {
      #expect(text.accessibilityFrame.maxY <= again.accessibilityFrame.minY, "the text is squeezed beside the buttons")
    }

    shown.model.content = TypingContent(lock: .unlocked, isReady: true)
    NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
    let hide = try #require(await reader.finds("Hide Keyboard"), "\(reader.labels)")
    let lock = try #require(reader.element("Lock Typing"))
    #expect(hide.accessibilityFrame.maxX <= lock.accessibilityFrame.minX, "half of it is hidden")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func tappingTheScreenWhileUnlockedBringsUpTheKeyboardWhichTypesDirectly() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true), hasHardwareKeyboard: false)
    let typing = try #require(shown.window.first(TerminalTypingView.self))
    let comesUpByItself = await shown.window.becomes(within: 1) { typing.isFirstResponder }
    #expect(!comesUpByItself)
    try shown.tapTheScreen()
    #expect(await shown.window.becomes { typing.isFirstResponder })
    let keyboard = try #require(shown.window.window.firstResponder as? any UIKeyInput)
    keyboard.insertText("y")
    #expect(shown.model.inputs == [.key(TerminalKey(.character("y")))])

    shown.model.content = TypingContent(lock: .locked)
    #expect(await shown.window.becomes { !typing.isTypingOn })
    #expect(typing.isFirstResponder, "the next key couldn't ask for Face ID")
    keyboard.insertText("z")
    #expect(shown.model.inputs.count == 2, "the next key asks for nothing")
  }

  static let off = [
    TypingContent(lock: .locked), TypingContent(lock: .asking), TypingContent(lock: .unlocked, rest: .paused),
    TypingContent(lock: .unlocked, rest: .refused, reason: "Typing is off."),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: off) @MainActor
  func tappingTheScreenWhileTypingIsOffBringsUpNothing(content: TypingContent) async throws {
    let shown = try ShownTyping(content, hasHardwareKeyboard: false)
    let typing = try #require(shown.window.first(TerminalTypingView.self))
    try shown.tapTheScreen()
    #expect(await shown.window.becomes { shown.tapsHandled == 1 })
    #expect(!typing.isFirstResponder)
    #expect(shown.model.inputs.isEmpty && shown.model.begins == 0)

    shown.model.content = TypingContent(lock: .unlocked, isReady: true)
    #expect(await AccessibilityClient(shown.window).finds("Lock Typing") != nil)
    try shown.tapTheScreen()
    #expect(await shown.window.becomes { typing.isFirstResponder })
  }

  @Test @MainActor
  func theComposeBarKeepsWhatWasNotSent() {
    let model = TypingModel(TypingContent(lock: .unlocked, isReady: true))
    var draft = "one\ntwo"
    model.accepts = false
    model.actions.send(&draft, pressesReturn: true)
    #expect(draft == "one\ntwo")
    #expect(model.inputs == [.paste("one\ntwo", pressesReturn: true)])
    model.accepts = true
    model.actions.send(&draft, pressesReturn: false)
    #expect(draft.isEmpty)
    model.actions.send(&draft, pressesReturn: true)
    #expect(
      model.inputs == [.paste("one\ntwo", pressesReturn: true), .paste("one\ntwo", pressesReturn: false)],
      "an empty draft sends nothing")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func commandReturnSendsTheComposedText() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true))
    let field = try #require(shown.window.first(UITextView.self))
    field.insertText("one")
    let send = try #require(field.keyCommands?.first { $0.input == "\r" && $0.modifierFlags == .command })
    let action = try #require(send.action)
    #expect(field.canPerformAction(action, withSender: send))
    field.perform(action, with: send)
    #expect(shown.model.inputs == [.paste("one", pressesReturn: true)])
    #expect(await shown.window.becomes { field.text.isEmpty })

    shown.model.content = TypingContent(lock: .unlocked)
    field.insertText("two")
    #expect(await shown.window.becomes { !field.canPerformAction(action, withSender: send) })
    #expect(shown.model.inputs.count == 1 && field.text == "two")
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func photosGoToTheSessionThatIsOnScreenWhenThePickerOpens() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true))
    #expect(await AccessibilityClient(shown.window).finds("Send Photos")?.accessibilityActivate() == true)
    let root = try #require(shown.window.window.rootViewController)
    try #require(await shown.window.becomes { root.presentedViewController != nil })
    #expect(shown.model.pickersOpened == 1, "nothing was chosen yet, and its session is already settled")
    root.dismiss(animated: false)
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func aHeldKeyStopsForGoodOnceItsSessionDidNotTakeIt() async throws {
    let clock = ManualClock()
    let typing = TypedInto(clock: clock)
    let down = HardwareKey(usage: .keyboardDownArrow, unmodified: UIKeyCommand.inputDownArrow, modifiers: [])
    #expect(typing.view.pressed(down))
    try #require(await clock.hasSleeper())
    typing.accepts = false
    clock.advance(by: TerminalTypingView.repeatDelay)
    try #require(await clock.hasSleeper())
    typing.accepts = true
    #expect(clock.advance(by: TerminalTypingView.repeatInterval) == 0)
    #expect(typing.view.released(down) && typing.view.pressed(down))
    #expect(typing.inputs.count == 2)
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func eachQuickKeySendsItsOwnKey() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true))
    let accessibility = AccessibilityClient(shown.window)
    let screen = Self.screen("")
    let keys = ["1": "1", "2": "2", "3": "3", "Escape": "\u{1B}", "Return": "\r", "Control C": "\u{03}"]
    for (name, sent) in keys.sorted(by: { $0.key < $1.key }) {
      let before = shown.model.inputs.count
      #expect(await accessibility.finds(name)?.accessibilityActivate() == true, "\(name)")
      let inputs = shown.model.inputs[before...]
      #expect(inputs.count == 1, "\(name): \(inputs)")
      #expect(inputs.map(screen.bytes).reduce(Data(), +) == Data(sent.utf8), "\(name)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false]) @MainActor
  func theComposeBarSendsExactlyWhatWasTyped(pressesReturn: Bool) async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true))
    let field = try #require(shown.window.first(UITextView.self))
    let typed = "  two  spaces\n\nand a blank line, then spaces \t\n  "
    field.insertText(typed)
    #expect(shown.model.draft == typed)
    let send = try #require(await AccessibilityClient(shown.window).finds("Send"))
    if pressesReturn {
      #expect(send.accessibilityActivate())
    } else {
      let insert = try #require(send.accessibilityCustomActions?.first { $0.name == "Insert Without Return" })
      #expect(insert.actionHandler?(insert) == true)
    }
    #expect(await shown.window.becomes { !shown.model.inputs.isEmpty })
    #expect(shown.model.inputs == [.paste(typed, pressesReturn: pressesReturn)])
  }

  @Test(.timeLimit(.minutes(1))) @MainActor
  func theComposeBarWritesWhatIsTyped() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true))
    let field = try #require(shown.window.first(UITextView.self))
    #expect(field.smartQuotesType == .no && field.smartDashesType == .no && field.smartInsertDeleteType == .no)
    #expect(field.autocapitalizationType == .none)
    let height = field.bounds.height
    field.insertText("git log --oneline\n\"two\"\nthree")
    #expect(shown.model.draft == "git log --oneline\n\"two\"\nthree")
    #expect(await shown.window.becomes { field.bounds.height > height * 1.5 }, "it grows with the text")
    shown.model.draft = ""
    #expect(await shown.window.becomes { field.text.isEmpty && field.bounds.height == height })
    #expect(shown.model.inputs.isEmpty)
  }
}

@MainActor
final class TypedInto {
  let view: TerminalTypingView
  private(set) var inputs: [TypingInput] = []
  /// Everything handed on, taken or not, by whether it came from a key that is still held.
  private(set) var tries: [Bool] = []
  var accepts = true

  init(clock: any Clock<Duration> = ManualClock()) {
    view = TerminalTypingView(clock: clock)
    view.isTypingOn = true
    view.press = { [weak self] in
      TypingPress { input, isRepeat in
        guard let self else { return false }
        self.tries.append(isRepeat)
        guard self.accepts else { return false }
        self.inputs.append(input)
        return true
      }
    }
  }

  nonisolated deinit {}
}

@MainActor
@Observable
final class TypingModel {
  var content: TypingContent
  var draft = ""
  var accepts = true
  private(set) var inputs: [TypingInput] = []
  private(set) var begins = 0
  private(set) var pickersOpened = 0

  init(_ content: TypingContent) { self.content = content }

  nonisolated deinit {}

  var actions: TypingActions {
    TypingActions(
      begin: { self.begins += 1 }, lock: {},
      press: {
        TypingPress { input, _ in
          self.inputs.append(input)
          return self.accepts
        }
      }, coverChanged: { _ in },
      pickPhotos: {
        self.pickersOpened += 1
        return { _ in }
      })
  }
}

@MainActor
final class ShownTyping {
  let model: TypingModel
  let window: ShownWindow
  private let taps = TapCount()
  var tapsHandled: Int { taps.count }

  init(_ content: TypingContent, hasHardwareKeyboard: Bool = true) throws {
    let model = TypingModel(content)
    let screen = TerminalScreen()
    screen.apply(.screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data("ready".utf8))))
    self.model = model
    window = try ShownWindow(
      Content(
        model: model, screen: screen, keyboard: TypingKeyboard(hasHardwareKeyboard: { hasHardwareKeyboard })))
    window.window.makeKeyAndVisible()
  }

  nonisolated deinit {}

  func tapTheScreen() throws {
    let scroll = try #require(window.first(TerminalScrollView.self))
    let recognizers = scroll.gestureRecognizers ?? []
    try #require(recognizers.contains(scroll.tap) && scroll.tap.isEnabled)
    for case let other as UITapGestureRecognizer in recognizers where other != scroll.tap { other.state = .failed }
    scroll.tap.addTarget(taps, action: #selector(TapCount.tapped))
    scroll.tap.state = .ended
  }

  private struct Content: View {
    @Bindable var model: TypingModel
    let screen: TerminalScreen
    let keyboard: TypingKeyboard

    var body: some View {
      TypingSessionView(
        content: model.content, draft: $model.draft, actions: model.actions,
        screen: { TerminalScreenView(screen: screen) }, keyboard: keyboard)
    }
  }
}

@MainActor
private final class TapCount: NSObject {
  private(set) var count = 0

  nonisolated deinit {}

  @objc func tapped() { count += 1 }
}

extension UIView {
  fileprivate var firstResponder: UIView? {
    isFirstResponder ? self : subviews.lazy.compactMap(\.firstResponder).first
  }
}

private struct OffBar {
  var content: TypingContent
  var says: [String]
  var offers: String

  init(_ content: TypingContent, says: [String], offers: String) {
    (self.content, self.says, self.offers) = (content, says, offers)
  }
}
