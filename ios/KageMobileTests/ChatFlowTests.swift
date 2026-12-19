import Foundation
import Testing

@testable import KageMobileKit

/// The whole way over SSH: the app, sshd, the real gate, and a conversation file that is being written.
@MainActor
@Suite(.serialized)
struct ChatFlowTests {
  private func phone(on claude: FakeClaude) async throws -> LivePhone {
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)
    return phone
  }

  private func finish(_ phone: LivePhone, _ claude: FakeClaude) async throws {
    await phone.leave()
    claude.session.removeTab()
    let report = try await claude.session.end()
    #expect(report.input.isEmpty, "the session got input")
    #expect(report.sizes.isEmpty, "the session was resized")
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeTabShowsItsConversationAndNewMessagesAppearByThemselves() async throws {
    let claude = try await FakeClaude()
    try claude.write(
      .user("Make the greeting friendlier"), .thinking("A secret thought"), .assistant("I'll read the file first."),
      .step("t1", "Read", ["file_path": "/app/Greeting.swift"]), .result("t1", "func greet() {}"))
    let phone = try await phone(on: claude)
    let first = ["> Make the greeting friendlier", "I'll read the file first.", "[Read] /app/Greeting.swift"]
    #expect(await phone.chats(first), "\(phone.chatTexts)")
    #expect(phone.connection?.watchesStarted == 0, "the terminal is watched behind the chat")

    let finishRow = try claude.writeHalf(.assistant("Now it says good morning."))
    #expect(await phone.becomes(within: 2) { phone.chatTexts != first } == false, "half a row shows")
    try finishRow()
    #expect(await phone.chats(first + ["Now it says good morning."]), "\(phone.chatTexts)")
    #expect(!phone.chatTexts.joined().contains("secret"))
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aLongConversationOpensAtItsEndAndOlderMessagesLoadUpToTheFirst() async throws {
    let claude = try await FakeClaude()
    let texts = (1...200).map { "message \($0)" }
    try claude.write(texts.map { .assistant($0) })
    let phone = try await phone(on: claude)
    #expect(await phone.becomes { phone.chatTexts.last == texts.last }, "\(phone.chatTexts.suffix(3))")
    #expect(phone.chatTexts.count < texts.count, "the whole conversation came at once")
    for _ in 1...10 where phone.chat?.hasOlder == true {
      let shown = phone.chatTexts.count
      phone.send(.chat(.olderWanted))
      #expect(await phone.becomes { phone.chatTexts.count > shown }, "no older messages came")
    }
    #expect(phone.chatTexts == texts)
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aStepOpensToItsCommandAndOutputAndAFileChangeToADiff() async throws {
    let claude = try await FakeClaude()
    let patch: [String: Any] = [
      "oldStart": 1, "oldLines": 3, "newStart": 1, "newLines": 3,
      "lines": [" func greet() {", "-  old()", "+  new()", " }"],
    ]
    try claude.write(
      .step("t1", "Bash", ["command": "make test", "description": "Run the tests"]),
      .result("t1", "2 tests failed", isError: true),
      .step("t2", "Edit", ["file_path": "/app/a.swift", "old_string": "  old()", "new_string": "  new()"]),
      .result("t2", "Updated", toolUseResult: ["filePath": "/app/a.swift", "structuredPatch": [patch]]))
    let phone = try await phone(on: claude)
    #expect(await phone.chats(["[Bash] Run the tests", "[Edit] /app/a.swift"]), "\(phone.chatTexts)")
    phone.send(.chat(.stepTapped("t1")))
    phone.send(.chat(.stepTapped("t2")))
    #expect(
      await phone.becomes {
        phone.connection?.chat.details["t1"]?.shown != nil && phone.connection?.chat.details["t2"]?.shown != nil
      })
    let details = try #require(phone.connection?.chat.details)
    #expect(details["t1"]?.shown?.input == "make test")
    #expect(details["t1"]?.shown?.output == "2 tests failed")
    #expect(details["t1"]?.shown?.diff == nil)
    #expect(details["t2"]?.shown?.path == "/app/a.swift")
    #expect(
      details["t2"]?.shown?.diff == [.same("func greet() {"), .removed("  old()"), .added("  new()"), .same("}")])
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func theChatFollowsItsTabToANewConversationAndBackToAnEarlierOne() async throws {
    let claude = try await FakeClaude()
    try claude.write(.user("The first one"), .assistant("Yes."))
    let phone = try await phone(on: claude)
    #expect(await phone.chats(["> The first one", "Yes."]))
    let first = claude.conversation

    try claude.startConversation()
    #expect(await phone.becomes { phone.chat?.place == .empty }, "\(phone.chatTexts)")
    try claude.write(.user("The second one"))
    #expect(await phone.chats(["> The second one"]), "\(phone.chatTexts)")

    try claude.resume(first)
    try claude.write(.assistant("Back again."))
    #expect(await phone.chats(["> The first one", "Yes.", "Back again."]), "\(phone.chatTexts)")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func whatWasSaidWhileTheConnectionWasDownShowsOnceAfterwards() async throws {
    let claude = try await FakeClaude()
    try claude.write(.assistant("one"), .assistant("two"))
    let phone = try await phone(on: claude)
    #expect(await phone.chats(["one", "two"]))
    try await KageE2E().dropConnections()
    #expect(await phone.becomes { phone.connection?.phase != .connected })
    #expect(phone.chatTexts == ["one", "two"], "the messages went away with the connection")
    try claude.write(.assistant("three"))
    #expect(await phone.chats(["one", "two", "three"]), "\(phone.chatTexts)")
    try claude.write(.assistant("four"))
    #expect(await phone.chats(["one", "two", "three", "four"]), "\(phone.chatTexts)")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func messagesCutWhileTheConnectionWasDownAreGoneAfterwards() async throws {
    let claude = try await FakeClaude()
    func message(_ number: Int, _ word: String) -> String { "\(word) \(number + 1000)" }
    try claude.write((1...100).map { .assistant(message($0, "early")) })
    let phone = try await phone(on: claude)
    #expect(await phone.becomes { phone.chatTexts.last == message(100, "early") })
    try #require(phone.chatTexts.first == message(41, "early"), "\(phone.chatTexts.first ?? "")")
    try await KageE2E().dropConnections()
    #expect(await phone.becomes { phone.connection?.phase != .connected })
    try claude.cut(keeping: 45)
    try claude.write((46...110).map { .assistant(message($0, "later")) })
    #expect(await phone.becomes { phone.chatTexts.last == message(110, "later") }, "\(phone.chatTexts.suffix(3))")
    #expect(phone.chatTexts == (51...110).map { message($0, "later") }, "\(phone.chatTexts.prefix(12))")
    phone.send(.chat(.olderWanted))
    let all = (1...45).map { message($0, "early") } + (46...110).map { message($0, "later") }
    #expect(await phone.chats(all), "\(phone.chatTexts.prefix(12))")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aDroppedConnectionKeepsEveryMessageThatWasLoaded() async throws {
    let claude = try await FakeClaude()
    let texts = (1...100).map { "message \($0)" }
    try claude.write(texts.map { .assistant($0) })
    let phone = try await phone(on: claude)
    #expect(await phone.becomes { phone.chatTexts.count == 60 }, "\(phone.chatTexts.count)")
    phone.send(.chat(.olderWanted))
    #expect(await phone.chats(texts))
    try await KageE2E().dropConnections()
    #expect(await phone.becomes { phone.connection?.phase != .connected })
    let news = (101...160).map { "message \($0)" }
    try claude.write(news.map { .assistant($0) })
    var shortest = phone.chatTexts.count
    let isBack = await phone.becomes {
      shortest = min(shortest, phone.chatTexts.count)
      return phone.chatTexts.last == news.last
    }
    #expect(isBack && shortest == 100, "loads again what was on screen: \(shortest)")
    #expect(phone.chatTexts == texts + news, "\(phone.chatTexts.count)")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func switchingBetweenTwoTabsShowsOnlyTheConversationOfTheOneOnScreen() async throws {
    let first = try await FakeClaude()
    let second = try await FakeClaude()
    try first.write(.assistant("in the first"))
    try second.write(.assistant("in the second"))
    let phone = try await phone(on: first)
    #expect(await phone.chats(["in the first"]))
    phone.open(second.session.tab)
    #expect(phone.chatTexts.isEmpty, "the first conversation shows in the second tab")
    try first.write(.assistant("unseen"))
    #expect(await phone.chats(["in the second"]), "\(phone.chatTexts)")
    phone.open(first.session.tab)
    #expect(await phone.chats(["in the first", "unseen"]), "\(phone.chatTexts)")
    second.session.removeTab()
    try await second.session.end()
    try await finish(phone, first)
  }

  @Test(.timeLimit(.minutes(2)))
  func whenClaudeEndsTheChatStaysAndTheTerminalIsOneTapAway() async throws {
    let claude = try await FakeClaude()
    try claude.write(.assistant("Goodbye."))
    let phone = try await phone(on: claude)
    #expect(await phone.chats(["Goodbye."]))
    try await claude.end()
    #expect(
      await phone.becomes { phone.chat?.status?.text == "Claude has ended." },
      "\(String(describing: phone.chat?.status))")
    #expect(phone.chatTexts == ["Goodbye."])
    phone.send(.faceChosen(.terminal))
    #expect(try await phone.shows(await claude.session.lines()))
    try await finish(phone, claude)
  }
}
