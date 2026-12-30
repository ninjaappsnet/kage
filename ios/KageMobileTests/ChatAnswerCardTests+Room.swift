import Testing
import UIKit

@testable import KageMobileKit

/// How light each pixel of a part of the screen is.
struct ScreenPart {
  let width: Int
  let tones: [UInt8]

  struct NeverStill: Error {}

  var darkest: Int { Int(tones.min() ?? 0) }

  /// Whether both show the same, though one may stand up to two pixels beside the other.
  func isAlike(_ other: ScreenPart) -> Bool {
    width == other.width && tones.count == other.tones.count && isFound(in: other) && other.isFound(in: self)
  }

  private func isFound(in other: ScreenPart) -> Bool {
    let height = tones.count / width
    return tones.indices.allSatisfy { index in
      let (row, column) = (index / width, index % width)
      return (max(0, row - 2)...min(height - 1, row + 2)).contains { row in
        (max(0, column - 2)...min(width - 1, column + 2)).contains {
          abs(Int(other.tones[row * width + $0]) - Int(tones[index])) <= 60
        }
      }
    }
  }
}

/// Where the card is, in the coordinates of the screen, as UIKit lays it out.
extension ShownCard {
  private var window: UIWindow { app.window.window }

  /// The messages and the lists are collection views, the fields text views.
  private func scroll() -> UIScrollView? {
    window.all(UIScrollView.self).first { !($0 is UICollectionView) && !($0 is UITextView) }
  }

  /// The part of the card one can see: between the bars its content may run under.
  func seen() throws -> CGRect {
    let scroll = try #require(scroll(), "the card has no scroll view")
    return scroll.frameOnScreen.inset(by: scroll.adjustedContentInset)
  }

  func barBottom() throws -> CGFloat { try #require(window.all(UINavigationBar.self).last).frameOnScreen.maxY }

  func boxTop() throws -> CGFloat { try #require(app.window.first(ComposeTextView.self)).frameOnScreen.minY }

  func boxBottom() throws -> CGFloat { try #require(app.window.first(ComposeTextView.self)).frameOnScreen.maxY }

  /// Where everything is, for a failed expectation.
  var places: String {
    let card = (try? seen()).map { "\($0.minY) to \($0.maxY)" } ?? "nowhere"
    let box = (try? boxTop()).map { "\($0)" } ?? "nowhere"
    let send = frame("Send to Claude").map { "\($0.minY) to \($0.maxY)" } ?? "nowhere"
    return "card \(card), bar ends \((try? barBottom()) ?? -1), box begins \(box), Send \(send)"
  }

  func scrollToTheEnd() throws {
    let scroll = try #require(scroll())
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    scroll.setContentOffset(CGPoint(x: 0, y: max(end, -scroll.adjustedContentInset.top)), animated: false)
  }

  func scrollToTheTop() throws {
    let scroll = try #require(scroll())
    scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
  }

  func scroll(by points: CGFloat) throws {
    let scroll = try #require(scroll())
    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
    let target = min(max(scroll.contentOffset.y + points, -scroll.adjustedContentInset.top), end)
    scroll.setContentOffset(CGPoint(x: 0, y: target), animated: false)
  }

  func offset() throws -> CGFloat { try #require(scroll()).contentOffset.y }

  /// How far the card is read, wherever its first line in sight is drawn.
  func offsetFromTheBar() throws -> CGFloat { try offset() + #require(scroll()).adjustedContentInset.top }

  /// What scrolls inside the card, a field for words aside.
  func innerScrollViews() throws -> [UIScrollView] {
    let scroll = try #require(scroll())
    return window.all(UIScrollView.self).filter {
      $0 !== scroll && $0.isDescendant(of: scroll) && !($0 is UITextView)
    }
  }

  func isOn(_ label: String) -> Bool {
    reader.element(label).map { !$0.accessibilityTraits.contains(.notEnabled) } == true
  }

  /// Whether this part of the screen, as it is drawn, has more than one colour.
  func hasInk(in part: CGRect) throws -> Bool {
    let tones = try picture(of: part).tones
    return Int(tones.max() ?? 0) - Int(tones.min() ?? 0) > 60
  }

  /// This part of the screen, from whole pixels.
  func picture(of part: CGRect) throws -> ScreenPart {
    let scale = window.traitCollection.displayScale
    let part = CGRect(
      x: (part.minX * scale).rounded() / scale, y: (part.minY * scale).rounded() / scale, width: part.width.rounded(),
      height: part.height.rounded())
    let origin = window.frame.origin
    let image = UIGraphicsImageRenderer(size: part.size).image { _ in
      window.drawHierarchy(
        in: window.bounds.offsetBy(dx: origin.x - part.minX, dy: origin.y - part.minY), afterScreenUpdates: true)
    }
    let drawn = try #require(image.cgImage)
    let (width, height) = (drawn.width, drawn.height)
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.draw(drawn, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return ScreenPart(width: width, tones: Array(UnsafeBufferPointer(start: pixels, count: width * height)))
  }

  /// This row once it stands still, just below the card's upper edge or as near to it as the card goes.
  func pictureAtRest(of label: String) async throws -> ScreenPart {
    let first = try #require(frame(label), "\(label): \(reader.labels)")
    try scroll(by: first.minY - (seen().minY + 40))
    var last: ScreenPart?
    for _ in 0..<40 {
      await passes()
      let now = try picture(of: #require(frame(label)))
      if now.tones == last?.tones { return now }
      last = now
    }
    throw ScreenPart.NeverStill()
  }

  func frame(_ label: String) -> CGRect? { reader.element(label)?.accessibilityFrame }

  /// A window as high and wide as a small iPhone, at the bottom of the screen, where the keyboard comes up.
  func isOnASmallPhone() throws {
    let screen = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
    window.frame = CGRect(x: 0, y: screen.maxY - 667, width: 375, height: 667)
  }

  func use(_ text: UIContentSizeCategory) { window.traitOverrides.preferredContentSizeCategory = text }

  /// The labels from the top of the screen down, of these that are there.
  func order(of labels: [String]) -> [String] {
    labels.compactMap { label in frame(label).map { (label, $0.minY) } }.sorted { $0.1 < $1.1 }.map(\.0)
  }
}

extension UIView {
  fileprivate var frameOnScreen: CGRect {
    let origin = window?.frame.origin ?? .zero
    return frameInWindow.offsetBy(dx: origin.x, dy: origin.y)
  }
}

extension ChatAnswerCardTests {
  private static let long = [AnswerSamples.colour, AnswerSamples.fruit, AnswerSamples.colour, AnswerSamples.fruit]

  private func longCard(_ text: UIContentSizeCategory, onASmallPhone: Bool = false) async throws -> ShownCard {
    let card = try await ShownCard()
    if onASmallPhone { try card.isOnASmallPhone() } else { try card.fillsTheScreen() }
    card.use(text)
    try await card.list([ClaudeRequest(id: AnswerSamples.request(1).id, questions: Self.long)])
    try #require(await card.reader.finds("Your own words") != nil, "\(card.reader.labels)")
    return card
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityLarge])
  func aLongCardLeavesConversationInSightAndItsEndIsReachable(_ text: UIContentSizeCategory) async throws {
    let card = try await longCard(text)
    let (bar, box) = try (card.barBottom(), card.boxTop())
    let leavesRoom = await card.app.window.becomes(within: 3) {
      (try? card.seen().minY).map { $0 >= bar + 0.2 * (box - bar) } == true
    }
    #expect(leavesRoom, "the card takes the room of the conversation: \(card.places)")
    let seen = try card.seen()
    #expect(seen.maxY <= box, "the card runs under the message box: \(card.places)")
    #expect(seen.height >= 0.5 * (box - bar), "the card scrolls in \(seen.height) of \(box - bar) points")
    let first = try #require(card.frame("Colour"))
    #expect(first.minY >= seen.minY, "the first row \(first) is above \(seen)")
    try await reachesSend(card)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [UIContentSizeCategory.large, .accessibilityLarge])
  func withTheKeyboardUpTheCardStaysBetweenTheBarAndTheMessageBox(_ text: UIContentSizeCategory) async throws {
    try await staysInItsRoomUnderTheKeyboard(longCard(text))
  }

  @Test(
    .timeLimit(.minutes(1)), .enabled("a small iPhone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: [UIContentSizeCategory.accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func onASmallPhoneWithTheKeyboardUpTheCardStaysInItsRoomToo(_ text: UIContentSizeCategory) async throws {
    try await staysInItsRoomUnderTheKeyboard(longCard(text, onASmallPhone: true))
  }

  private func staysInItsRoomUnderTheKeyboard(_ card: ShownCard) async throws {
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    let isOverTheKeyboard = await card.app.window.becomes(within: 3) {
      (try? card.boxBottom()).map { $0 <= keyboard.top } == true
    }
    #expect(isOverTheKeyboard, "the message box is under the keyboard, which begins at \(keyboard.top): \(card.places)")
    let (seen, bar, box) = try (card.seen(), card.barBottom(), card.boxTop())
    #expect(seen.minY >= bar - 1, "the card runs under the bar: \(card.places)")
    #expect(seen.maxY <= box, "the card runs under the message box: \(card.places)")
    #expect(seen.height > 0, "nothing of the card can be seen: \(card.places)")
    try await reachesSend(card)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
  func ownWordsThatGrowKeepTheirLastLineInSight(_ text: UIContentSizeCategory) async throws {
    let card = try await longCard(text)
    try await card.readsDown()
    let field = try #require(card.fields.last)
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    try #require(await comesToRest(field, in: card), "the field never comes in sight: \(card.places)")
    let before = field.bounds.height
    for _ in 0..<60 where field.bounds.height <= before {
      field.insertText("between green and blue ")
      _ = await card.app.window.becomes(within: 0.2) { field.bounds.height > before }
    }
    try #require(field.bounds.height > before, "the field stays one line high")
    let isInSight = await card.app.window.becomes(within: 3) {
      guard let end = field.selectedTextRange?.end, let seen = try? card.seen() else { return false }
      let caret = field.convert(field.caretRect(for: end), to: nil)
      return caret.minY >= seen.minY && caret.maxY <= seen.maxY
    }
    #expect(isInSight, "the field is at \(field.frameOnScreen): \(card.places)")
  }

  /// iOS scrolls to a field that got the keyboard after the keyboard is up. Nobody types before they see it.
  private func comesToRest(_ field: UITextView, in card: ShownCard) async -> Bool {
    var (last, frames) = (CGRect.null, 0)
    return await card.app.window.becomes {
      let now = field.frameOnScreen
      frames = now == last ? frames + 1 : 0
      last = now
      return frames >= 20 && (try? card.seen()).map { now.minY >= $0.minY && now.maxY <= $0.maxY + 1 } == true
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [UIContentSizeCategory.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge], [true, false])
  func aClosedCardSaysSoAndIsPutAwayWithoutScrolling(_ text: UIContentSizeCategory, _ isCommand: Bool) async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    card.use(text)
    let first =
      isCommand
      ? AllowSamples.request(1, AllowSamples.long)
      : ClaudeRequest(id: AnswerSamples.request(1).id, questions: Self.long)
    let next = ClaudeRequest(id: AnswerSamples.request(2).id, questions: Self.long.reversed())
    try await card.list([first])
    try #require(await card.reader.finds(isCommand ? "Allow Once" : "Your own words") != nil, "\(card.reader.labels)")
    try card.scroll(by: 40)
    await card.passes()
    let place = try card.offset()
    card.app.mac.list(ClaudeRequestList(requests: [next]))
    try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(10))")
    await card.passes()
    let now = try card.offset()
    #expect(now == place, "the app scrolled the card from \(place) to \(now): \(card.places)")
    let (bar, box) = try (card.barBottom(), card.boxTop())
    for label in ["Claude no longer asks this.", "Done"] {
      let frame = try #require(card.frame(label))
      #expect(frame.minY >= bar && frame.maxY <= box, "\(label) is at \(frame), between \(bar) and \(box)")
    }
    try await card.chat.tap("Done")
    try #require(await card.reader.finds("Fruit") != nil, "\(card.reader.labels)")
    await card.passes()
    let (seen, header) = try (card.seen(), #require(card.frame("Fruit")))
    #expect(
      header.minY >= seen.minY && header.maxY <= seen.maxY, "the next card's first row is at \(header) in \(seen)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardWithoutRoomIsNotSeen() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try #require(await card.app.window.becomes { card.app.state.projects.chatAnswer.card?.view != nil })
    let window = card.app.window.window
    let whole = window.frame
    window.frame.size.height = try whole.height - (card.boxTop() - card.barBottom())
    #expect(
      await card.app.window.becomes { card.app.state.projects.chatAnswer.card?.view == nil },
      "a card pressed to nothing counts as seen: \(card.places)")
    window.frame = whole
    #expect(await card.app.window.becomes { card.app.state.projects.chatAnswer.card?.view != nil })
  }

  @Test(.timeLimit(.minutes(1)))
  func aShortCardIsAsHighAsWhatItSays() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try #require(await card.reader.finds("Send to Claude") != nil)
    let (seen, send) = (try card.seen(), try #require(card.frame("Send to Claude")))
    #expect(send.maxY <= seen.maxY && send.maxY >= seen.maxY - 24, "\(send) in \(seen)")
    let box = try card.boxTop()
    #expect(abs(seen.maxY - box) < 40, "\(card.places)")
  }

  @Test(.timeLimit(.minutes(1)))
  func onceItWasSentTheOutcomeComesFirstAndTheAnswerIsNoLongerWhatClaudeWillBeTold() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    let lines = [
      "Claude will be told", "Your answer", "Which colour? Blue", "Sending…", "Sent to Claude",
      "Sent to Claude.",
    ]
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Blue")
    #expect(await card.shows("Which colour? Blue"))
    #expect(card.order(of: lines) == ["Claude will be told", "Which colour? Blue"])
    await card.settle()
    try await card.chat.tap("Send to Claude")
    #expect(await card.shows("Sending…"))
    #expect(card.order(of: lines) == ["Sending…", "Your answer", "Which colour? Blue"])
    #expect(await card.chat.goesOut())
    card.app.typing.answerRun(.success(AnswerSamples.reply(.sent)))
    #expect(await card.shows("Sent to Claude"))
    #expect(card.order(of: lines) == ["Sent to Claude", "Your answer", "Which colour? Blue"])
    card.app.mac.list(ClaudeRequestList(requests: []))
    #expect(await card.shows("Sent to Claude."))
    #expect(card.order(of: lines) == ["Your answer", "Which colour? Blue", "Sent to Claude."])
  }

  @Test(.timeLimit(.minutes(1)))
  func whileTheAnswerCanStillGoOutTheCardSaysWhatClaudeWillBeTold() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Red")
    await card.settle()
    try await card.chat.tap("Send to Claude")
    #expect(await card.chat.goesOut())
    card.app.typing.answerRun(.failure(KageSSHError.closed))
    let unknown = "It isn't known whether the answer arrived."
    #expect(await card.shows(unknown))
    let closed = unknown + " Claude no longer asks this."
    let lines = [unknown, "Claude will be told", "Your answer", "Which colour? Red", "Send Again", closed]
    #expect(card.order(of: lines) == [unknown, "Claude will be told", "Which colour? Red", "Send Again"])
    card.app.mac.list(ClaudeRequestList(requests: []))
    #expect(await card.shows(closed))
    #expect(card.order(of: lines) == ["Your answer", "Which colour? Red", closed])
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardThatClosedBeforeItsAnswerWasSentSaysNotSent() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Red")
    #expect(await card.shows("Claude will be told"))
    card.app.mac.list(ClaudeRequestList(requests: []))
    #expect(await card.shows("Claude no longer asks this."))
    let lines = ["Claude will be told", "Your answer", "Not sent", "Which colour? Red"]
    #expect(card.order(of: lines) == ["Not sent", "Which colour? Red"])
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardThatClosedAfterItsAnswerWasRefusedSaysNotSent() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    try await card.pick("Red")
    await card.settle()
    try await card.chat.tap("Send to Claude")
    #expect(await card.chat.goesOut())
    card.app.typing.answerRun(.success(AnswerSamples.reply(.closed)))
    #expect(await card.shows(ChatAnswerWords.closed))
    card.app.mac.list(ClaudeRequestList(requests: []))
    let closed = "Not sent. Claude no longer asks this."
    #expect(await card.shows(closed))
    let lines = [ChatAnswerWords.closed, "Claude will be told", "Your answer", "Not sent", "Which colour? Red", closed]
    #expect(card.order(of: lines) == ["Your answer", "Which colour? Red", closed])
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardThatClosedWithNothingChosenSumsNothingUp() async throws {
    let card = try await ShownCard()
    try card.fillsTheScreen()
    try await card.list([AnswerSamples.request(1, AnswerSamples.colour)])
    #expect(await card.shows("Red"))
    card.app.mac.list(ClaudeRequestList(requests: []))
    #expect(await card.shows("Claude no longer asks this."))
    #expect(card.order(of: ["Claude will be told", "Your answer", "Not sent"]).isEmpty, "\(card.reader.labels)")
  }

  private func reachesSend(_ card: ShownCard) async throws {
    let isReached = await card.app.window.becomes(within: 3) {
      try? card.scrollToTheEnd()
      guard let send = card.frame("Send to Claude"), let seen = try? card.seen() else { return false }
      return send.maxY <= seen.maxY && (send.minY >= seen.minY || send.height > seen.height)
    }
    #expect(isReached, "Send can't be reached: \(card.places)")
  }
}
