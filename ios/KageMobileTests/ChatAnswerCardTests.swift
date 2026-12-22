import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// The chat with a card, as the device shows it.
@MainActor
struct ShownCard {
  let chat: ShownChat

  init(showing page: DeviceChatPage = ChatPages.talk(2).page(1...2)) async throws {
    chat = try await ShownChat(showing: page)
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

  func shows(_ text: String) async -> Bool {
    await app.window.becomes { (reader.labels + reader.hints).contains { $0.contains(text) } }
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
    for text in [
      "Which colour?", "Colour", "Red", "Like a post box", "Blue", "Like the sea", "Which fruit?", "Fruit", "Apple",
      "Sour", "Pear", "Sweet", "Plum", "Both", "Choose one", "Choose any",
    ] {
      #expect(await card.shows(text), "\(text) isn't drawn: \(card.reader.labels)")
    }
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
      "👩‍👩‍👧 Ask the family", "Line⟨U+2028⟩break",
    ] {
      #expect(await card.shows(text), "\(text) isn't drawn: \(card.reader.labels)")
    }
    #expect(!card.reader.labels.contains { $0.unicodeScalars.contains("\u{202E}") }, "\(card.reader.labels)")
    #expect(ChatAnswerWords.plain("a\u{0007}b\tc\nd\u{00AD}e") == "a⟨U+0007⟩b\tc\nd⟨U+00AD⟩e")
  }

  @Test
  func everyDefaultIgnorableScalarIsDrawnAsItsCode() {
    var checked = 0
    for value in UInt32(0)...0x10FFFF {
      guard let scalar = Unicode.Scalar(value), scalar.properties.isDefaultIgnorableCodePoint else { continue }
      let label = "Yes" + String(scalar)
      let code = "⟨U+" + String(format: "%04X", value) + "⟩"
      #expect(ChatAnswerWords.plain(label) == "Yes" + code, "U+\(String(format: "%04X", value)) is drawn invisibly")
      checked += 1
    }
    #expect(checked > 200)
    for hidden in ["\u{FE00}", "\u{FE0F}", "\u{E0101}", "\u{180B}", "\u{180F}"] {
      #expect(ChatAnswerWords.plain("Yes" + hidden) != "Yes" + hidden)
    }
    #expect(ChatAnswerWords.plain("❤\u{FE0F}") == "❤\u{FE0F}")
  }

  @Test(.timeLimit(.minutes(1)))
  func sendWaitsUntilEveryQuestionIsAnsweredAndTheCardHasSettledAndSaysWhatClaudeWillBeTold() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour)])
    #expect(await card.isEnabled("Send to Claude") == false)
    try await card.chat.tap("Red")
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
  func theAppSaysSentWhenTheMacConfirmedItAndNeverThatClaudeTookIt() async throws {
    let card = try await ShownCard()
    try await card.list([Samples.request(1, Samples.colour)])
    try await card.chat.tap("Blue")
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
    try await card.chat.tap("Red")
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
    #expect(await card.isEnabled("Red") == false)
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
