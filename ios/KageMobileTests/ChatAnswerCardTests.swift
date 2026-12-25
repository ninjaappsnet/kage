import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// The chat with a card, as the device shows it.
@MainActor
struct ShownCard {
  let chat: ShownChat

  init(
    showing page: DeviceChatPage? = ChatPages.talk(2).page(1...2), answering snapshot: MacSnapshot = .withClaude()
  ) async throws {
    chat = try await ShownChat(showing: page, answering: snapshot)
  }

  var app: AppWithMac { chat.app }
  var reader: AccessibilityClient { chat.reader }

  func list(_ requests: [ClaudeRequest], waiting: ClaudeWaiting? = nil) async throws {
    let wasOpened = await app.window.becomes { !app.mac.requests.isEmpty }
    try #require(wasOpened, "no requests channel was opened")
    app.mac.list(ClaudeRequestList(requests: requests, waiting: waiting))
  }

  func settle() async { await app.clock.advance(by: ChatAnswerPresenter.settling) }

  func isEnabled(_ label: String) async -> Bool? {
    guard let button = await reader.finds(label) else { return nil }
    return !button.accessibilityTraits.contains(.notEnabled)
  }

  /// An option's button, which says what it draws: its label, then its description.
  func option(_ label: String) async -> NSObject? {
    await reader.finds { $0 == label || $0.hasPrefix(label + ", ") }
  }

  func isOptionEnabled(_ label: String) async -> Bool? {
    guard let button = await option(label) else { return nil }
    return !button.accessibilityTraits.contains(.notEnabled)
  }

  func pick(_ label: String) async throws {
    let button = try #require(await option(label), "\(reader.labels)")
    try #require(await app.window.becomes { !button.accessibilityTraits.contains(.notEnabled) }, "\(label) is off")
    try #require(button.accessibilityActivate())
  }

  /// What VoiceOver reads is what the card draws: SwiftUI takes it from the drawn text, and nothing sets it apart.
  func shows(_ text: String) async -> Bool {
    await app.window.becomes { reader.labels.contains { $0.contains(text) } }
  }
}

/// What R2 names, from Unicode's own properties: every character that draws nothing by itself, and every direction
/// character. Only a line break is drawn as a break.
enum DrawnNothing {
  static let invisibleLetters: Set<UInt32> = [0x115F, 0x1160, 0x3164, 0xFFA0, 0x2800]

  static func names(_ scalar: Unicode.Scalar) -> Bool {
    let properties = scalar.properties
    if scalar == "\n" { return false }
    if scalar == "\u{FFFC}" { return true }
    if properties.isDefaultIgnorableCodePoint || properties.isBidiControl { return true }
    if invisibleLetters.contains(scalar.value) { return true }
    switch properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: return true
    case .spaceSeparator: return scalar != " "
    default: return false
    }
  }

  static func code(_ scalar: Unicode.Scalar) -> String { "⟨U+" + String(format: "%04X", scalar.value) + "⟩" }

  static func codes(_ text: String) -> String {
    text.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " ")
  }

  /// The text as UIKit draws it on the simulator.
  static func drawing(_ text: String) -> Data {
    let drawn = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
    let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 60)).image { _ in drawn.draw(at: .zero) }
    return image.pngData() ?? Data()
  }

  /// The characters that leave no mark in a font, each drawn alone.
  static func withoutInk(_ scalars: [Unicode.Scalar], in font: UIFont) throws -> [Unicode.Scalar] {
    let (width, height) = (96, 64)
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue))
    let pixels = try #require(context.data)
    let blank = [UInt8](repeating: 0, count: width * height)
    return scalars.filter { scalar in
      autoreleasepool {
        memset(pixels, 0, blank.count)
        context.textPosition = CGPoint(x: 32, y: 24)
        let drawn = NSAttributedString(string: String(scalar), attributes: [.font: font])
        CTLineDraw(CTLineCreateWithAttributedString(drawn), context)
        return memcmp(pixels, blank, blank.count) == 0
      }
    }
  }

  static func question(_ first: String, _ second: String) -> Data {
    let question: [String: Any] = [
      "question": "Which one?", "header": "One", "multiSelect": false,
      "options": [["label": first, "description": "a"], ["label": second, "description": "b"]],
    ]
    return (try? JSONSerialization.data(withJSONObject: ["questions": [question]])) ?? Data()
  }
}

@MainActor
@Suite(.serialized)
struct ChatAnswerCardTests {
  private typealias Samples = AnswerSamples

  @Test(.timeLimit(.minutes(1)))
  func everyQuestionIsDrawnWithItsOptionsAndTheirDescriptionsAndAFieldForOwnWords() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour, Samples.fruit)])
    let claudes = [
      "Which colour?", "Colour", "Red", "Like a post box", "Blue", "Like the sea", "Which fruit?", "Fruit", "Apple",
      "Sour", "Pear", "Sweet", "Plum", "Both",
    ]
    for text in claudes + ["Choose one", "Choose any"] {
      #expect(await card.shows(text), "\(text) isn't drawn: \(card.reader.labels)")
    }
    for option in ["Red, Like a post box", "Blue, Like the sea", "Apple, Sour", "Pear, Sweet", "Plum, Both"] {
      #expect(card.reader.element(option) != nil, "\(option) isn't what its button draws: \(card.reader.labels)")
    }
    let hinted = card.reader.hints.filter { hint in claudes.contains(where: hint.contains) }
    #expect(hinted.isEmpty, "Claude's words are read in a hint, which isn't drawn: \(hinted)")
    #expect(card.reader.all("Your own words").count == 2, "\(card.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func hiddenAndDirectionCharactersAreDrawnAsTheirCodes() async throws {
    let tricky = ClaudeQuestion(
      text: "Delete \u{2066}the backup\u{2069}?", header: "Back\u{200B}up",
      options: [
        .init(label: "Keep\u{202E}eteleD", description: "Nothing\u{FEFF} changes"),
        .init(label: "👩‍👩‍👧 Ask the family", description: "Line\u{2028}break"),
      ], allowsSeveral: false)
    let card = try await ShownCard()
    try await card.list([Samples.request(1, tricky)])
    for text in [
      "Delete ⟨U+2066⟩the backup⟨U+2069⟩?", "Back⟨U+200B⟩up", "Keep⟨U+202E⟩eteleD", "Nothing⟨U+FEFF⟩ changes",
      "👩⟨U+200D⟩👩⟨U+200D⟩👧 Ask the family", "Line⟨U+2028⟩break",
    ] {
      #expect(await card.shows(text), "\(text) isn't drawn: \(card.reader.labels)")
    }
    let raw = card.reader.labels.filter { $0.unicodeScalars.contains(where: DrawnNothing.names) }
    #expect(raw.isEmpty, "drawn raw: \(raw.map(DrawnNothing.codes))")
    #expect(ChatAnswerWords.plain("a\u{0007}b\tc\nd\u{00AD}e") == "a⟨U+0007⟩b⟨U+0009⟩c\nd⟨U+00AD⟩e")
  }

  @Test(.timeLimit(.minutes(1)))
  func optionsWithATabOrAnObjectCharacterAreToldApartOnTheCardAndInWhatClaudeWillBeTold() async throws {
    let alike = ClaudeQuestion(
      text: "Delete the backup?", header: "Backup",
      options: [
        .init(label: "Yes", description: "Keep a copy"), .init(label: "Yes\t", description: "Keep none"),
        .init(label: "Yes\u{FFFC}", description: "Ask again"),
      ], allowsSeveral: false)
    let card = try await ShownCard()
    try await card.list([Samples.request(1, alike)])
    #expect(await card.option("Yes⟨U+0009⟩") != nil, "\(card.reader.labels)")
    #expect(await card.option("Yes⟨U+FFFC⟩") != nil, "\(card.reader.labels)")
    try await card.pick("Yes⟨U+0009⟩")
    #expect(await card.shows("Delete the backup? Yes⟨U+0009⟩"), "\(card.reader.labels)")
    try await card.pick("Yes⟨U+FFFC⟩")
    #expect(await card.shows("Delete the backup? Yes⟨U+FFFC⟩"), "\(card.reader.labels)")
  }

  @Test
  func everyCharacterThatDrawsNothingIsDrawnAsItsCodeWhereverItStands() {
    let named = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter(DrawnNothing.names)
    #expect(named.count > 800_000)
    var raw: [String] = []
    for scalar in named {
      let hidden = String(scalar)
      for text in [
        hidden, hidden + "Yes", "Yes" + hidden, "😀" + hidden, "😀" + hidden + "😀", hidden + hidden,
        "\u{FE0F}" + hidden,
      ] where ChatAnswerWords.plain(text).unicodeScalars.contains(where: DrawnNothing.names) {
        raw.append(DrawnNothing.codes(text))
      }
    }
    #expect(raw.isEmpty, "\(raw.count) drawn raw, as in: \(raw.prefix(20))")
    let wrong = named.filter { scalar in
      let (hidden, code) = (String(scalar), DrawnNothing.code(scalar))
      return ChatAnswerWords.plain("Yes" + hidden) != "Yes" + code
        || ChatAnswerWords.plain("😀" + hidden + "😀") != "😀" + code + "😀"
    }
    #expect(wrong.isEmpty, "\(wrong.count) not drawn as their code, as in: \(wrong.prefix(20).map(DrawnNothing.code))")
    #expect(ChatAnswerWords.plain("Yes\u{FE0F}\u{FE0F}") == "Yes⟨U+FE0F⟩⟨U+FE0F⟩")
    #expect(ChatAnswerWords.plain("❤\u{FE0F}") == "❤⟨U+FE0F⟩", "a selector is drawn as its code also after an emoji")
    #expect(ChatAnswerWords.plain("😀\u{200D}😀") == "😀⟨U+200D⟩😀", "a joiner too, also between two emoji")
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      UIFont.preferredFont(forTextStyle: .body), .preferredFont(forTextStyle: .headline),
      .preferredFont(forTextStyle: .subheadline), .preferredFont(forTextStyle: .caption1),
      .monospacedSystemFont(ofSize: 15, weight: .regular),
    ])
  func everyCharacterLeftAsItIsLeavesInkInTheCardsFonts(_ font: UIFont) throws {
    let left = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter {
      ChatAnswerWords.plain(String($0)) == String($0)
    }
    #expect(left.count > 100_000)
    let marks = Unicode.Scalar.marks.filter { $0.properties.generalCategory != .enclosingMark }
    #expect(marks.allSatisfy { ChatAnswerWords.plain("a\($0)") == "a\($0)" })
    let blank = try DrawnNothing.withoutInk(left + marks, in: font).filter { $0 != " " && $0 != "\n" }
    #expect(blank.isEmpty, "\(blank.count) of \(left.count) draw nothing: \(blank.map(DrawnNothing.code))")
  }

  @Test(arguments: [
    ("\u{2764}\u{FE0F}", "\u{2764}\u{FE0F}\u{FE0F}"), ("\u{2764}\u{FE0F}", "\u{2764}\u{FE0F}\u{FE0E}"),
    ("\u{2764}\u{FE0F}", "\u{2764}\u{FE0E}"), ("\u{1F600}\u{1F600}", "\u{1F600}\u{200D}\u{1F600}"),
    ("\u{1F600}", "\u{1F600}\u{1F600}"), ("Yes\u{FE0F}", "Yes\u{FE0F}\u{FE0F}"), ("\u{1F600}", "\u{1F600}\u{FE0F}"),
    ("Yes", "Yes\t"), ("Yes", "Yes\u{FFFC}"), ("Yes", "Yes\u{F850}"), ("a\nb", "a\t\nb"),
  ])
  func optionsThatLookAlikeAreDrawnApart(_ first: String, _ second: String) {
    let (one, other) = (ChatAnswerWords.plain(first), ChatAnswerWords.plain(second))
    let pair = "[\(DrawnNothing.codes(first))] and [\(DrawnNothing.codes(second))]"
    #expect(DrawnNothing.drawing(one) != DrawnNothing.drawing(other), "\(pair) are drawn alike")
    let isTaken = ClaudeQuestions(input: DrawnNothing.question(first, second)) != nil
    #expect(!isTaken || one != other, "\(pair) are taken as two options that are drawn the same")
  }

  @Test
  func optionsThatAreTheSameLettersAreNotTakenAsTwo() {
    #expect(ClaudeQuestions(input: DrawnNothing.question("\u{00E9}", "e\u{0301}")) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func sendWaitsUntilEveryQuestionIsAnsweredAndTheCardHasSettledAndSaysWhatClaudeWillBeTold() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour)])
    #expect(await card.isEnabled("Send to Claude") == false)
    try await card.pick("Red")
    #expect(await card.shows("Claude will be told"), "\(card.reader.labels)")
    #expect(await card.shows("Which colour? Red"), "\(card.reader.labels)")
    #expect(await card.isEnabled("Send to Claude") == false, "it takes a tap before it settled")
    await card.settle()
    #expect(await card.isEnabled("Send to Claude") == true)
    try await card.chat.tap("Send to Claude")
    #expect(
      await card.app.window.becomes {
        card.app.state.projects.typing.waiting != nil || card.app.typing.connection != nil
      })
    #expect(await card.shows("Sending…"), "\(card.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aCardThatCameUnderAFileTakesNoTapUntilItHasBeenUncoveredForTheSettlingTime() async throws {
    let card = try await ShownCard()
    let root = try #require(card.app.window.window.rootViewController)
    card.app.send(.projects(.namedFileTapped(.scripted("/tmp/notes.txt", on: card.app.paired.id))))
    let files = card.app.mac.namedFiles
    try #require(await card.app.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: 5, mtime: 0))))
    try #require(await card.app.window.becomes { files.asks.count == 2 })
    files.answer(1, .success(.contents(Data("notes".utf8))))
    try #require(await card.reader.finds("notes") != nil, "\(card.reader.labels)")
    try await card.list([Samples.request(1, Samples.colour)])
    try #require(await card.app.window.becomes { card.app.state.projects.chatAnswer.card != nil })
    for _ in 0..<3 {
      await card.settle()
      _ = await card.app.window.becomes(within: 0.2) { false }
    }
    #expect(card.app.state.projects.chatAnswer.card?.isSettled == false, "it settled under the file")
    card.app.send(.projects(.named(.dismiss)))
    try #require(await card.app.window.becomes { root.presentedViewController == nil && root.view.window != nil })
    try await card.pick("Red")
    #expect(await card.isEnabled("Send to Claude") == false, "it takes a tap as soon as the file is closed")
    await card.app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    _ = await card.app.window.becomes(within: 0.2) { false }
    #expect(await card.isEnabled("Send to Claude") == false, "it takes a tap before it has been uncovered for 0.7 s")
    await card.app.clock.advance(by: .milliseconds(1))
    #expect(await card.app.window.becomes { card.app.state.projects.chatAnswer.card?.isSettled == true })
    #expect(await card.isEnabled("Send to Claude") == true)
  }

  @Test(.timeLimit(.minutes(1)))
  func theAppSaysSentWhenTheMacConfirmedItAndNeverThatClaudeTookIt() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour)])
    try await card.pick("Blue")
    await card.settle()
    try await card.chat.tap("Send to Claude")
    #expect(await card.chat.goesOut())
    card.app.typing.answerRun(.success(Samples.reply(.sent)))
    #expect(await card.shows("Sent to Claude"), "\(card.reader.labels)")
    #expect(!card.reader.labels.contains { $0.localizedCaseInsensitiveContains("answered") }, "\(card.reader.labels)")
    #expect(await card.isEnabled("Send to Claude") != true)
  }

  @Test(.timeLimit(.minutes(1)))
  func whenItIsUnknownTheCardSaysSoAndOffersTheSameAnswerAgain() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour)])
    try await card.pick("Red")
    await card.settle()
    try await card.chat.tap("Send to Claude")
    #expect(await card.chat.goesOut())
    card.app.typing.answerRun(.failure(KageSSHError.closed))
    #expect(await card.shows("It isn't known whether the answer arrived."), "\(card.reader.labels)")
    try await card.chat.tap("Send Again")
    #expect(await card.app.window.becomes { card.app.typing.answered.count == 2 })
    #expect(card.app.typing.answered.map(\.answer).allSatisfy { $0 == card.app.typing.answered[0].answer })
  }

  @Test(.timeLimit(.minutes(1)))
  func aClosedCardSaysSoWithoutButtonsUntilItIsPutAway() async throws {
    let card = try await ShownCard()
    let (first, second) = (Samples.request(1, Samples.colour), Samples.request(2, Samples.fruit))
    try await card.list([first])
    #expect(await card.shows("Which colour?"))
    card.app.mac.list(ClaudeRequestList(requests: [second]))
    #expect(await card.shows("Claude no longer asks this."), "\(card.reader.labels)")
    #expect(await card.isOptionEnabled("Red") == false)
    #expect(card.reader.element("Send to Claude") == nil)
    #expect(card.reader.element("Which fruit?") == nil, "a new card took the place of the one being read")
    try await card.chat.tap("Done")
    #expect(await card.shows("Which fruit?"), "\(card.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aQuestionInTheConversationGetsNoButtonsUntilKageListsItsRequest() async throws {
    let asking = ChatPages(rows: [.step(toolUseID: "t1", name: "AskUserQuestion", summary: "Which colour?")])
    let card = try await ShownCard(showing: asking.page(1...1))
    try await card.list([])
    #expect(await card.app.window.becomes { card.app.state.projects.chatAnswer.listed != nil })
    #expect(card.reader.element("Send to Claude") == nil, "\(card.reader.labels)")
    #expect(card.reader.all("Your own words").isEmpty, "\(card.reader.labels)")
    try await card.list([Samples.request(1, Samples.colour)])
    #expect(await card.shows("Like a post box"), "\(card.reader.labels)")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      (ClaudeWaiting.Kind.permission, "Claude asks for permission in the terminal."),
      (.question, "Claude asks a question in the terminal."), (.other, "Claude waits for you in the terminal."),
    ])
  func aPromptWithoutARequestHasNoButtonsButClaudesShortenedWordsAndTheTerminal(
    _ kind: ClaudeWaiting.Kind, _ said: String
  ) async throws {
    let card = try await ShownCard()
    try await card.list([], waiting: ClaudeWaiting(kind: kind, words: "Bash: rm\u{202E} -rf build"))
    #expect(await card.shows(said), "\(card.reader.labels)")
    #expect(await card.shows("Claude's words, shortened"), "\(card.reader.labels)")
    #expect(await card.shows("Bash: rm⟨U+202E⟩ -rf build"), "\(card.reader.labels)")
    #expect(card.reader.element("Send to Claude") == nil)
    let terminal = try #require(card.reader.all("Open Terminal").last, "\(card.reader.labels)")
    #expect(terminal.accessibilityActivate())
    #expect(await card.app.window.becomes { card.app.connection?.face == .terminal })
  }
}
