import Testing
import UIKit

@testable import KageMobileKit

extension TypingLongPasteTests {
  @Test(.timeLimit(.minutes(1)))
  func pastedOrDictatedIntoTheTerminalItIsRefusedWithTheWords() async throws {
    let typing = try await HostedTyping()
    let reader = AccessibilityClient(typing.window)
    try typing.tapTerminal()
    let terminal = try typing.terminal()
    let ways: [(name: String, type: () -> Void)] = [
      ("paste", { terminal.paste(nil) }), ("dictation", { terminal.insertText(Self.tooLong) }),
      (
        "an input method",
        {
          terminal.setMarkedText(Self.tooLong, selectedRange: NSRange(location: 0, length: 0))
          terminal.unmarkText()
        }
      ),
    ]
    terminal.pasteboardText = { Self.tooLong }
    var written: [String] = []
    for way in ways {
      way.type()
      #expect(await reader.finds(Self.words) != nil, "\(way.name): \(reader.labels)")
      #expect(typing.written == written, "\(way.name)")
      #expect(typing.phone.controls.input(.key(TerminalKey(.text("x")))))
      written.append("x")
      let isGone = await typing.window.becomes { reader.element(Self.words) == nil }
      #expect(isGone, "\(way.name): the words stay after the next input")
      #expect(typing.written == written, "\(way.name)")
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [430, 760])
  func atTheLargestTextTheWordsTakeOnlyTheRoomTheKeysAndTheBoxLeave(height: CGFloat) async throws {
    let refused = TypingContent(lock: .unlocked, isReady: true, inputProblem: Self.words)
    let shown = try ShownTyping(refused, hasHardwareKeyboard: false)
    let window = shown.window.window
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    window.frame.size.height = height
    shown.model.draft = String(repeating: "Please read this log. ", count: 100)
    let reader = AccessibilityClient(shown.window)
    let words = try #require(await reader.finds(Self.words), "\(reader.labels)")
    let box = try #require(shown.window.first(ComposeTextView.self))
    let key = try #require(reader.element("Return"))
    let send = try #require(reader.element("Send"))
    let isInSight = await shown.window.becomes {
      key.accessibilityFrame.minY >= 0 && send.accessibilityFrame.maxY <= height
        && box.frameInWindow.minY - key.accessibilityFrame.maxY >= 60
    }
    #expect(isInSight, "\(key.accessibilityFrame) \(box.frameInWindow) \(send.accessibilityFrame)")
    #expect(words.accessibilityFrame.minY >= key.accessibilityFrame.maxY)
    #expect(words.accessibilityFrame.minX >= 0 && words.accessibilityFrame.maxX <= window.bounds.width)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [TypingContent.Lock.unlocked, .locked])
  func atTheLargestTextWithoutAKeyboardTheWordsAreWholeAndTheTerminalKeepsRoom(lock: TypingContent.Lock) async throws {
    let refused = TypingContent(lock: lock, isReady: lock == .unlocked, inputProblem: Self.words)
    let shown = try ShownTyping(refused, hasHardwareKeyboard: false)
    let window = shown.window.window
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    window.frame.size.height = 760
    shown.model.draft = String(repeating: "Please read this log. ", count: 100)
    let reader = AccessibilityClient(shown.window)
    let words = try #require(await reader.finds(Self.words), "\(reader.labels)")
    let above = try #require(await reader.finds(lock == .unlocked ? "Return" : "Unlock Typing"), "\(reader.labels)")
    let box = try #require(shown.window.first(ComposeTextView.self))
    let terminal = try #require(shown.window.first(TerminalTypingView.self))
    let isWhole = await shown.window.becomes {
      words.accessibilityFrame.minY >= above.accessibilityFrame.maxY
        && words.accessibilityFrame.maxY <= box.frameInWindow.minY && terminal.frameInWindow.height >= 40
    }
    #expect(isWhole, "\(words.accessibilityFrame) \(box.frameInWindow) \(terminal.frameInWindow)")
  }

  /// Upright, under the title bar of the phone the test runs on.
  @Test(
    .timeLimit(.minutes(1)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: [TypingContent.Lock.unlocked, .locked])
  func onThisPhoneAtTheLargestTextTheTerminalKeepsRoomBesideTheWords(lock: TypingContent.Lock) async throws {
    let refused = TypingContent(lock: lock, isReady: lock == .unlocked, inputProblem: Self.words)
    let shown = try ShownTyping(refused, hasHardwareKeyboard: false)
    let window = shown.window.window
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    try shown.standsUnderATitleBar(on: window.screen.bounds.size)
    shown.model.draft = String(repeating: "Please read this log. ", count: 100)
    let reader = AccessibilityClient(shown.window)
    _ = try #require(await reader.finds(Self.words), "\(reader.labels)")
    let terminal = try #require(shown.window.first(TerminalTypingView.self))
    let box = try #require(shown.window.first(ComposeTextView.self))
    let keepsRoom = await shown.window.becomes(within: 3) { terminal.frameInWindow.height >= 40 }
    let words = try #require(reader.element(Self.words))
    let seen = words.scrollViewsAround.reduce(words.accessibilityFrame) { $0.intersection($1.shown) }
    let room = "\(shown.pageInsets) of \(window.bounds.size), \(seen.height) points of the words in sight"
    let places = "\(terminal.frameInWindow) \(words.accessibilityFrame) \(box.frameInWindow)"
    #expect(keepsRoom && seen.height >= 40, "\(room): \(places)")
  }

  @Test(.timeLimit(.minutes(1)))
  func wordsThatDoNotFitShowThatTheyScroll() async throws {
    let shown = try ShownTyping(TypingContent(lock: .unlocked, isReady: true), hasHardwareKeyboard: false)
    let window = shown.window.window
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    window.frame.size.height = 430
    shown.model.draft = String(repeating: "Please read this log. ", count: 100)
    let reader = AccessibilityClient(shown.window)
    _ = try #require(await reader.finds("Return"), "\(reader.labels)")
    shown.model.content.inputProblem = Self.words
    let flashes = await shown.window.becomes { Self.scrollIndicators(in: window).contains { $0.alpha > 0 } }
    #expect(flashes, "\(Self.scrollIndicators(in: window))")
  }

  private static func scrollIndicators(in view: UIView) -> [UIView] {
    if let scroll = view as? UIScrollView, !(view is UITextView), scroll.contentSize.height > scroll.bounds.height {
      return scroll.subviews.filter {
        String(describing: type(of: $0)).contains("ScrollIndicator") && $0.frame.height > $0.frame.width
      }
    }
    return view.subviews.flatMap(scrollIndicators)
  }

  @Test(.timeLimit(.minutes(1)))
  func sentFromTheBoxItStaysThereUnderTheWords() async throws {
    let typing = try await HostedTyping()
    let reader = AccessibilityClient(typing.window)
    let box = try typing.composeBar()
    try #require(box.becomeFirstResponder())
    box.insertText(Self.tooLong)
    let send = try #require(await reader.finds("Send"), "\(reader.labels)")
    try #require(await typing.window.becomes { !send.accessibilityTraits.contains(.notEnabled) })
    #expect(send.accessibilityActivate())
    let words = try #require(await reader.finds(Self.words), "\(reader.labels)")
    #expect(box.text == Self.tooLong && typing.written.isEmpty)
    #expect(words.accessibilityFrame.maxY <= box.frameInWindow.minY, "the words aren't over the box")
    #expect(await reader.performCustomAction("Insert Without Return", of: "Send"))
    #expect(box.text == Self.tooLong && typing.written.isEmpty)

    await typing.phone.type(.lockTapped)
    #expect(await reader.finds("Unlock Typing") != nil)
    #expect(reader.element(Self.words) != nil, "the words go when typing is locked")
    #expect(try typing.composeBar().text == Self.tooLong)
  }
}

extension ShownTyping {
  /// As the app shows the page: the title bar above it and the room at the bottom of the screen are the system's own.
  func standsUnderATitleBar(on screen: CGSize) throws {
    let page = try #require(window.window.rootViewController)
    window.window.rootViewController = nil
    page.title = "Session"
    page.navigationItem.largeTitleDisplayMode = .never
    window.window.rootViewController = UINavigationController(rootViewController: page)
    window.window.frame = CGRect(origin: .zero, size: screen)
    window.window.layoutIfNeeded()
  }

  var pageInsets: UIEdgeInsets {
    (window.window.rootViewController as? UINavigationController)?.topViewController?.view.safeAreaInsets ?? .zero
  }
}
